import Foundation
import Observation

/// サイドバーのお気に入り行に表示する「今夜の星空指数」1 件分の表示データ。
struct FavoriteTonightScore: Equatable, Sendable {
    private(set) var score: Int
    private(set) var tier: StarGazingIndex.Tier
    let bortleClass: Double?
    let computedAt: Date
    /// このスコアが対象とする観測夜（列のタイムゾーンの暦日 0 時）。夜が切り替わったらキャッシュを無効にする。
    let observationDate: Date
    /// 観測モードごとに補正した点数。総合（`.general`）は `score` と同じ値。
    var scoresByMode: [ObservationMode: Int] = [:]

    /// 指定の観測モードで補正した表示用の値を返す。メイン画面と同じ補正で、点数の食い違いを防ぐ。
    func adjusted(for mode: ObservationMode) -> FavoriteTonightScore {
        guard let modeScore = scoresByMode[mode], modeScore != score else { return self }
        var adjusted = self
        adjusted.score = modeScore
        adjusted.tier = StarGazingIndex.tier(forScore: modeScore)
        return adjusted
    }
}

/// お気に入り地点ごとの「今夜の星空指数」をまとめて計算し、キャッシュして公開する。
///
/// `WeatherKitService.fetchWeatherSnapshot` は 1 時間・最大 10 地点のメモリキャッシュを持つが、
/// お気に入りがそれより多い場合や TTL 切れでは 1 件につき WeatherKit 呼び出しが 1 回発生する。
/// そのため指数自体も TTL（`cacheLifetime`）でキャッシュし、呼び出し回数を抑える。
@MainActor
@Observable
final class FavoriteTonightScoreProvider {
    /// 計算結果を再利用する有効期間（秒）。
    static let cacheLifetime: TimeInterval = 3600
    /// 取得に失敗した地点を再試行するまでの待ち時間（秒）。`force` のときは無視する。
    static let failureRetryInterval: TimeInterval = 300

    private(set) var scoresByFavoriteID: [UUID: FavoriteTonightScore] = [:]
    private(set) var isRefreshing = false

    @ObservationIgnored private let weatherService: any WeatherProviding
    @ObservationIgnored private let lightPollutionService: any LightPollutionProviding
    @ObservationIgnored private let calculationService: any NightCalculating
    @ObservationIgnored private let referenceDateProvider: () -> Date
    /// 更新要求が重なった際に古い結果で上書きしないための世代カウンタ。
    @ObservationIgnored private var refreshGeneration = 0
    /// 地点ごとの直近の取得失敗時刻。バックオフ判定に使う。
    @ObservationIgnored private var lastFailureByFavoriteID: [UUID: Date] = [:]

    init(
        weatherService: any WeatherProviding,
        lightPollutionService: any LightPollutionProviding,
        calculationService: any NightCalculating,
        referenceDateProvider: @escaping () -> Date = Date.init
    ) {
        self.weatherService = weatherService
        self.lightPollutionService = lightPollutionService
        self.calculationService = calculationService
        self.referenceDateProvider = referenceDateProvider
    }

    /// 指定地点の最新スコアを返す。未計算なら nil。
    func score(for favoriteID: UUID) -> FavoriteTonightScore? {
        scoresByFavoriteID[favoriteID]
    }

    /// キャッシュが古い（または未取得の）お気に入りだけを対象に今夜の指数を計算する。
    /// - Parameter force: true なら TTL を無視して対象全件を再計算する。
    func refreshIfNeeded(favorites: [FavoriteLocation], force: Bool = false) async {
        let referenceDate = referenceDateProvider()

        // 削除済みのお気に入りのキャッシュを刈り込む。
        let favoriteIDs = Set(favorites.map(\.id))
        if scoresByFavoriteID.keys.contains(where: { !favoriteIDs.contains($0) }) {
            scoresByFavoriteID = scoresByFavoriteID.filter { favoriteIDs.contains($0.key) }
        }
        lastFailureByFavoriteID = lastFailureByFavoriteID.filter { favoriteIDs.contains($0.key) }

        let targets = favorites.filter { favorite in
            if !force, let failedAt = lastFailureByFavoriteID[favorite.id],
               referenceDate.timeIntervalSince(failedAt) < Self.failureRetryInterval {
                return false
            }
            guard !force, let cached = scoresByFavoriteID[favorite.id] else { return true }
            return referenceDate.timeIntervalSince(cached.computedAt) >= Self.cacheLifetime
                || cached.observationDate != observationDate(for: favorite, referenceDate: referenceDate)
        }
        guard !targets.isEmpty else { return }

        refreshGeneration += 1
        let generation = refreshGeneration
        isRefreshing = true
        defer {
            // 後発の更新が走っている場合は、そちらに isRefreshing の解除を任せる。
            if generation == refreshGeneration {
                isRefreshing = false
            }
        }

        // 「今夜」（観測日）は地点ごとに異なる（時差や深夜〜明け方の前夜）ため、地点ごとに 1 列の行列を作る。
        // まとめて計算すると列が最も早い観測日にそろい、他の地点で終わった夜の指数を出してしまう。
        // 取得に失敗した地点は既存値を残し、成功した地点だけを差し替える。
        // 地点ごとに、更新が世代交代していない間は完了次第反映する（途中でやめても完了分は失われない）。
        // 地点は最大 `maxConcurrentRefreshes` 件ずつ並行して取得し、完了した順に反映する。
        let weatherService = self.weatherService
        let lightPollutionService = self.lightPollutionService
        let calculationService = self.calculationService
        await withTaskGroup(of: (FavoriteLocation, ComparisonMatrix).self) { group in
            var pendingTargets = targets[...]
            var runningCount = 0
            while true {
                while runningCount < Self.maxConcurrentRefreshes,
                      !Task.isCancelled,
                      let target = pendingTargets.popFirst() {
                    runningCount += 1
                    group.addTask {
                        let matrix = await ComparisonController.computeMatrix(
                            referenceDate: referenceDate,
                            locations: [target],
                            dayCount: 1,
                            weatherService: weatherService,
                            lightPollutionService: lightPollutionService,
                            calculationService: calculationService
                        )
                        return (target, matrix)
                    }
                }
                guard let (target, matrix) = await group.next() else { break }
                runningCount -= 1
                guard generation == refreshGeneration, !Task.isCancelled else {
                    group.cancelAll()
                    return
                }
                apply(matrix, for: target, referenceDate: referenceDate)
            }
        }
    }

    /// 同時に計算するお気に入りの上限。ComparisonController の地点並列数とそろえる。
    private static let maxConcurrentRefreshes = 3

    /// 1 地点分の計算結果をキャッシュへ反映する。
    private func apply(_ matrix: ComparisonMatrix, for target: FavoriteLocation, referenceDate: Date) {
        // 天気の取得に失敗した結果は正規の値として保存しない。
        // 既存値は同じ観測夜のものだけ残し、過去の夜の値は「今夜」として出さないよう取り除く。
        guard !matrix.weatherFailedLocationIDs.contains(target.id),
              let tonight = matrix.dates.first,
              let cell = matrix.cellsByID[ComparisonCell.makeID(locationID: target.id, date: tonight)],
              let index = cell.index
        else {
            lastFailureByFavoriteID[target.id] = referenceDate
            if let cached = scoresByFavoriteID[target.id],
               cached.observationDate != observationDate(for: target, referenceDate: referenceDate) {
                scoresByFavoriteID[target.id] = nil
            }
            return
        }
        lastFailureByFavoriteID[target.id] = nil
        // 観測モードは後から切り替えられるため、全モード分の点数をここで求めておく。
        let scoresByMode = Dictionary(uniqueKeysWithValues: ObservationMode.allCases.map { mode in
            (mode, cell.adjusted(for: mode, referenceDate: referenceDate).index?.score ?? index.score)
        })
        scoresByFavoriteID[target.id] = FavoriteTonightScore(
            score: index.score,
            tier: index.tier,
            bortleClass: cell.bortleClass,
            computedAt: referenceDate,
            observationDate: tonight,
            scoresByMode: scoresByMode
        )
    }

    /// その地点の「今夜」にあたる観測夜（列のタイムゾーンの暦日）。
    private func observationDate(for favorite: FavoriteLocation, referenceDate: Date) -> Date {
        ComparisonController.makeDates(
            referenceDate: referenceDate,
            dayCount: 1,
            timeZone: .current,
            locations: [favorite]
        ).first ?? referenceDate
    }
}
