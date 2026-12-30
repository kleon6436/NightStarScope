// MARK: - AppIcons

enum AppIcons {
    enum Navigation {
        static let locationPin      = "mappin.circle.fill"
        static let locationPinPlain = "mappin"
        static let calendar         = "calendar"
        static let currentLocation  = "location.fill"
    }
    enum Astronomy {
        static let star         = "star"
        static let starFill     = "star.fill"
        static let moonStars    = "moon.stars"
        static let moonZzz      = "moon.zzz"
        static let sparkles     = "sparkles"
        static let planet       = "circle.circle.fill"
        static let moonFill     = "moon.fill"
        static let meteorRadiant = "sparkle"
        // 月相（8段階）
        static let moonPhaseNew             = "moonphase.new.moon"
        static let moonPhaseWaxingCrescent  = "moonphase.waxing.crescent"
        static let moonPhaseFirstQuarter    = "moonphase.first.quarter"
        static let moonPhaseWaxingGibbous   = "moonphase.waxing.gibbous"
        static let moonPhaseFull            = "moonphase.full.moon"
        static let moonPhaseWaningGibbous   = "moonphase.waning.gibbous"
        static let moonPhaseLastQuarter     = "moonphase.last.quarter"
        static let moonPhaseWaningCrescent  = "moonphase.waning.crescent"
        /// 南半球向けに左右を反転した月相シンボルの接尾辞（例: moonphase.waxing.crescent.inverse）。
        static let moonPhaseSouthernSuffix  = ".inverse"
        // 月齢カレンダー
        static let darkNight        = "star.fill"
        static let moonAge          = "moon"
        static let illumination     = "circle.lefthalf.filled"
        static let moonlightLow     = "moon"
        static let moonlightModerate = "moon.haze"
        static let moonlightHigh    = "moon.fill"
    }
    enum Weather {
        static let cloud              = "cloud"
        static let cloudFill          = "cloud.fill"
        // 天気はすべて夜間の集計のため、晴天は太陽ではなく月で表す。
        static let clearNightFill     = "moon.stars.fill"
        static let partlyCloudyNightFill = "cloud.moon.fill"
        static let cloudFogFill       = "cloud.fog.fill"
        static let cloudDrizzleFill   = "cloud.drizzle.fill"
        static let cloudRainFill      = "cloud.rain.fill"
        static let cloudHeavyrainFill = "cloud.heavyrain.fill"
        static let cloudSnowFill      = "cloud.snow.fill"
        static let cloudSleetFill     = "cloud.sleet.fill"
        static let cloudBoltFill      = "cloud.bolt.fill"
        static let cloudBoltRainFill  = "cloud.bolt.rain.fill"
        static let drop               = "drop.fill"
    }
    enum Status {
        static let warning       = "exclamationmark.triangle"
    }
    enum Controls {
        static let chevronLeft  = "chevron.left"
        static let chevronRight = "chevron.right"
        static let chevronDown  = "chevron.down"
    }
    enum Observation {
        static let clock         = "clock"
        static let azimuthArrow  = "location.north.fill"
    }
}

