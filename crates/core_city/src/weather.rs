//! Deterministic weather simulation modifiers (D-018).
//!
//! The visual layer (`godot/weather.gd`) owns the rain and snow particles, and
//! this module mirrors its forecast exactly so the simulation and the HUD
//! describe the same day. The type and intensity are a hash of the simulated
//! day, the season, and the world seed, never the wall clock: the same save at
//! the same day always has the same weather on every machine.
//!
//! The modifiers are intentionally small and bounded:
//!
//! - rain slows active construction phases to [`RAIN_BUILD_SPEED`];
//! - snow slows them to [`SNOW_BUILD_SPEED`];
//! - winter raises residential heating demand to [`WINTER_HEATING_FACTOR`];
//! - clear weather is neutral, and a disabled layer is neutral for every
//!   season, so a save without weather enabled keeps its exact numbers.
//!
//! Nothing here reads a clock, a file, or Godot state.

/// Simulated seconds in one game day, matching the HUD clock and `weather.gd`.
pub const SECONDS_PER_DAY: f64 = 60.0;

/// Game days in one season.
pub const DAYS_PER_SEASON: u64 = 30;

/// Number of seasons in a year.
pub const SEASONS: u64 = 4;

/// Seed the visual layer uses when a world has none.
pub const DEFAULT_WEATHER_SEED: u64 = 2026;

/// Maximum deterministic horizontal wind speed in m/s, matching `weather.gd`.
pub const WIND_MAX_SPEED_MPS: f64 = 5.0;

/// Minimum strength fraction before the season bias, matching `weather.gd`.
pub const WIND_MIN_FRACTION: f64 = 0.25;

/// Build-speed multiplier on a clear day.
pub const CLEAR_BUILD_SPEED: f64 = 1.0;

/// Build-speed multiplier in rain.
pub const RAIN_BUILD_SPEED: f64 = 0.75;

/// Build-speed multiplier in snow.
pub const SNOW_BUILD_SPEED: f64 = 0.60;

/// Lowest accepted build-speed multiplier; a malformed input cannot stop work.
pub const MIN_BUILD_SPEED: f64 = 0.5;

/// Highest accepted build-speed multiplier; weather never speeds work up.
pub const MAX_BUILD_SPEED: f64 = 1.0;

/// Heating demand multiplier outside winter.
pub const NEUTRAL_HEATING_FACTOR: f64 = 1.0;

/// Residential heating demand multiplier in winter.
pub const WINTER_HEATING_FACTOR: f64 = 1.35;

/// One of the four seasons, in calendar order.
#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Hash)]
pub enum Season {
    /// Days 0–29.
    Spring,
    /// Days 30–59.
    Summer,
    /// Days 60–89.
    Autumn,
    /// Days 90–119.
    Winter,
}

impl Season {
    /// Every season, in calendar order.
    pub const ALL: [Self; 4] = [Self::Spring, Self::Summer, Self::Autumn, Self::Winter];

    /// Stable lowercase code used by the HUD and the bridge.
    #[must_use]
    pub const fn as_str(self) -> &'static str {
        match self {
            Self::Spring => "spring",
            Self::Summer => "summer",
            Self::Autumn => "autumn",
            Self::Winter => "winter",
        }
    }

    /// Index in `0..4`, the same value `weather.gd` uses.
    #[must_use]
    pub const fn index(self) -> u64 {
        match self {
            Self::Spring => 0,
            Self::Summer => 1,
            Self::Autumn => 2,
            Self::Winter => 3,
        }
    }
}

/// One weather condition the visual layer can draw.
#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Hash)]
pub enum WeatherCondition {
    /// No precipitation.
    Clear,
    /// Rain streaks.
    Rain,
    /// Snow.
    Snow,
}

impl WeatherCondition {
    /// Every condition, in `weather.gd` order.
    pub const ALL: [Self; 3] = [Self::Clear, Self::Rain, Self::Snow];

    /// Stable lowercase code used by the HUD and the bridge.
    #[must_use]
    pub const fn as_str(self) -> &'static str {
        match self {
            Self::Clear => "clear",
            Self::Rain => "rain",
            Self::Snow => "snow",
        }
    }
}

/// The forecast for one simulated day.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct WeatherForecast {
    /// Simulated day index, from midnight.
    pub day: u64,
    /// Season that day falls in.
    pub season: Season,
    /// Chosen condition.
    pub condition: WeatherCondition,
    /// Precipitation intensity in `0.0..=1.0`; zero when clear.
    pub intensity: f64,
}

/// Simulation modifiers derived from one forecast.
///
/// A disabled layer keeps [`Self::construction_speed`] and
/// [`Self::heating_demand`] at neutral `1.0`, so callers can apply the values
/// unconditionally and a disabled save keeps its exact numbers.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct WeatherModifiers {
    /// Whether weather affects the simulation at all.
    pub enabled: bool,
    /// Simulated day the modifiers describe.
    pub day: u64,
    /// Season that day falls in.
    pub season: Season,
    /// Chosen condition, still reported while disabled.
    pub condition: WeatherCondition,
    /// Precipitation intensity in `0.0..=1.0`.
    pub intensity: f64,
    /// Multiplier on construction phase progress, `MIN_BUILD_SPEED..=1.0`.
    pub construction_speed: f64,
    /// Multiplier on residential power demand, `1.0..=WINTER_HEATING_FACTOR`.
    pub heating_demand: f64,
}

impl WeatherModifiers {
    /// Neutral modifiers: no weather, clear, every multiplier exactly `1.0`.
    #[must_use]
    pub const fn neutral() -> Self {
        Self {
            enabled: false,
            day: 0,
            season: Season::Spring,
            condition: WeatherCondition::Clear,
            intensity: 0.0,
            construction_speed: 1.0,
            heating_demand: 1.0,
        }
    }

    /// Modifiers for one forecast; `enabled` false forces both multipliers to
    /// exactly `1.0` while keeping the forecast visible to the HUD.
    #[must_use]
    pub fn for_forecast(forecast: WeatherForecast, enabled: bool) -> Self {
        Self {
            enabled,
            day: forecast.day,
            season: forecast.season,
            condition: forecast.condition,
            intensity: forecast.intensity,
            construction_speed: if enabled {
                construction_speed_for(forecast.condition)
            } else {
                1.0
            },
            heating_demand: if enabled {
                heating_demand_for(forecast.season)
            } else {
                1.0
            },
        }
    }
}

/// Build-speed multiplier for a condition, clamped to the supported range.
#[must_use]
pub fn construction_speed_for(condition: WeatherCondition) -> f64 {
    let speed = match condition {
        WeatherCondition::Clear => CLEAR_BUILD_SPEED,
        WeatherCondition::Rain => RAIN_BUILD_SPEED,
        WeatherCondition::Snow => SNOW_BUILD_SPEED,
    };
    speed.clamp(MIN_BUILD_SPEED, MAX_BUILD_SPEED)
}

/// Heating-demand multiplier for a season.
#[must_use]
pub fn heating_demand_for(season: Season) -> f64 {
    if season == Season::Winter {
        WINTER_HEATING_FACTOR
    } else {
        NEUTRAL_HEATING_FACTOR
    }
}

/// Simulated day index for a clock reading; midnight boundaries match the HUD.
#[must_use]
pub fn day_for_seconds(sim_seconds: f64) -> u64 {
    if !sim_seconds.is_finite() || sim_seconds <= 0.0 {
        return 0;
    }
    let day = (sim_seconds / SECONDS_PER_DAY).floor();
    if day >= u64::MAX as f64 {
        u64::MAX
    } else {
        day as u64
    }
}

/// Season containing `day`.
#[must_use]
pub fn season_for(day: u64) -> Season {
    match (day / DAYS_PER_SEASON) % SEASONS {
        1 => Season::Summer,
        2 => Season::Autumn,
        3 => Season::Winter,
        _ => Season::Spring,
    }
}

/// Deterministic horizontal wind vector in m/s, matching `weather.gd`.
///
/// Positive `x` is east and positive `z` is south in Godot's world axes, so
/// north is `-z`. The vector is presentation-only: the simulation multipliers
/// never read it, and it is never saved.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct WindVector {
    /// East-west component in m/s.
    pub x: f64,
    /// North-south component in m/s.
    pub z: f64,
}

impl WindVector {
    /// Horizontal speed in m/s.
    #[must_use]
    pub fn speed(self) -> f64 {
        self.x.hypot(self.z)
    }
}

/// Deterministic forecast for a day and seed.
///
/// The arithmetic is a line-for-line port of `weather.gd::forecast_for`, so the
/// particles and the HUD can never disagree about the day.
#[must_use]
pub fn forecast_for(day: u64, seed: u64) -> WeatherForecast {
    let season = season_for(day);
    let hash = mix32(
        day.wrapping_mul(73_856_093)
            ^ seed.wrapping_mul(19_349_663)
            ^ (season.index() * 83_492_791),
    );
    let roll = f64::from(hash % 1000) / 1000.0;
    let chance = match season {
        Season::Winter => 0.46,
        Season::Autumn => 0.34,
        Season::Spring | Season::Summer => 0.30,
    };
    if roll >= chance {
        return WeatherForecast {
            day,
            season,
            condition: WeatherCondition::Clear,
            intensity: 0.0,
        };
    }
    let intensity = 0.35 + 0.65 * (f64::from((hash >> 10) % 1000) / 1000.0);
    let snow_roll = f64::from((hash >> 20) % 1000) / 1000.0;
    let snow = (season == Season::Winter && snow_roll < 0.8)
        || (season == Season::Autumn && snow_roll < 0.2)
        || (season == Season::Spring && snow_roll < 0.08);
    WeatherForecast {
        day,
        season,
        condition: if snow {
            WeatherCondition::Snow
        } else {
            WeatherCondition::Rain
        },
        intensity,
    }
}

/// Deterministic horizontal wind vector (m/s) for a day, season, and seed.
///
/// The arithmetic is a line-for-line port of `weather.gd::wind_vector`, so the
/// season panel and the visual particle wind can never disagree.
#[must_use]
pub fn wind_vector(day: u64, season: Season, seed: u64) -> WindVector {
    let hash = mix32(
        day.wrapping_mul(2_654_435_761)
            ^ seed.wrapping_mul(2_246_822_519)
            ^ (season.index() * 3_266_489_917),
    );
    let angle = std::f64::consts::TAU * f64::from(hash & 0xFFFF) / 65536.0;
    let raw = f64::from((hash >> 16) & 0xFFFF) / 65535.0;
    let mut strength = WIND_MIN_FRACTION + (1.0 - WIND_MIN_FRACTION) * raw;
    if season == Season::Winter {
        strength = (strength * 1.15).min(1.0);
    } else if season == Season::Summer {
        strength *= 0.75;
    }
    let speed = strength.clamp(0.0, 1.0) * WIND_MAX_SPEED_MPS;
    WindVector {
        x: angle.cos() * speed,
        z: angle.sin() * speed,
    }
}

/// Convenience wrapper reading the season from the day, matching `wind_for`.
#[must_use]
pub fn wind_for(day: u64, seed: u64) -> WindVector {
    wind_vector(day, season_for(day), seed)
}

/// Modifiers for one day and seed.
#[must_use]
pub fn modifiers_for(day: u64, seed: u64, enabled: bool) -> WeatherModifiers {
    WeatherModifiers::for_forecast(forecast_for(day, seed), enabled)
}

/// 32-bit integer hash matching `weather.gd::_mix32`.
fn mix32(value: u64) -> u32 {
    let mut hash = (value & 0xFFFF_FFFF) as u32;
    hash = (hash ^ (hash >> 16)).wrapping_mul(0x045D_9F3B);
    hash = (hash ^ (hash >> 16)).wrapping_mul(0x045D_9F3B);
    hash ^ (hash >> 16)
}

#[cfg(test)]
mod tests {
    use super::*;

    /// `weather.gd::forecast_for(day, 2026)` for days `0..=400`: `c` clear,
    /// `r` rain, `s` snow. Generated from the Godot contract and pinned here so
    /// a change to either side fails loudly.
    const FORECAST_CONDITIONS: &str = "rcccccccccrccrccrrsccccccrrrrscrrccrrcccrccccccccccrcccccccrcrccccrccccrccrccccrrscccccrcrsccsscsscccccsscsccccccrsscsrccrcrrcccrcrcrccccccccrrccccccrccrccccrcrcrcrrrcccrcccrrccccrrcccrcccccccrcrcccscccccccrcrcsccccccccscscrcrcscscssccccccscscrrccccccrcccccccrcccrrrcrsrccrcrcccccccccccrcccccccccccccrccccrrccccccsrrccrccrccccccrcscscccccsccccccsccccsccccccssccrcsrrrccccccccrcrcrrccccrcccrrcccccrrccc";

    /// `%.6f` intensities matching [`FORECAST_CONDITIONS`].
    const FORECAST_INTENSITIES: &str = "0.660050,0.000000,0.000000,0.000000,0.000000,0.000000,0.000000,0.000000,0.000000,0.000000,0.461800,0.000000,0.000000,0.568400,0.000000,0.000000,0.918100,0.511200,0.389650,0.000000,0.000000,0.000000,0.000000,0.000000,0.000000,0.855050,0.994800,0.398750,0.526150,0.712700,0.000000,0.621050,0.601550,0.000000,0.000000,0.550200,0.751050,0.000000,0.000000,0.000000,0.748450,0.000000,0.000000,0.000000,0.000000,0.000000,0.000000,0.000000,0.000000,0.000000,0.000000,0.444250,0.000000,0.000000,0.000000,0.000000,0.000000,0.000000,0.000000,0.907050,0.000000,0.933050,0.000000,0.000000,0.000000,0.000000,0.790050,0.000000,0.000000,0.000000,0.000000,0.537200,0.000000,0.000000,0.376000,0.000000,0.000000,0.000000,0.000000,0.979850,0.471550,0.866100,0.000000,0.000000,0.000000,0.000000,0.000000,0.651600,0.000000,0.728950,0.574250,0.000000,0.000000,0.387050,0.840750,0.000000,0.964900,0.784200,0.000000,0.000000,0.000000,0.000000,0.000000,0.361050,0.996750,0.000000,0.987650,0.000000,0.000000,0.000000,0.000000,0.000000,0.000000,0.987650,0.793300,0.816700,0.000000,0.354550,0.634700,0.000000,0.000000,0.367550,0.000000,0.956450,0.568400,0.000000,0.000000,0.000000,0.834250,0.000000,0.816050,0.000000,0.365600,0.000000,0.000000,0.000000,0.000000,0.000000,0.000000,0.000000,0.000000,0.825150,0.485200,0.000000,0.000000,0.000000,0.000000,0.000000,0.000000,0.409800,0.000000,0.000000,0.505350,0.000000,0.000000,0.000000,0.000000,0.780300,0.000000,0.938250,0.000000,0.573600,0.000000,0.542400,0.915500,0.850500,0.000000,0.000000,0.000000,0.728950,0.000000,0.000000,0.000000,0.940850,0.644450,0.000000,0.000000,0.000000,0.000000,0.565150,0.390950,0.000000,0.000000,0.000000,0.469600,0.000000,0.000000,0.000000,0.000000,0.000000,0.000000,0.000000,0.396150,0.000000,0.780300,0.000000,0.000000,0.000000,0.589850,0.000000,0.000000,0.000000,0.000000,0.000000,0.000000,0.000000,0.358450,0.000000,0.485850,0.000000,0.713350,0.000000,0.000000,0.000000,0.000000,0.000000,0.000000,0.000000,0.000000,0.779000,0.000000,0.819300,0.000000,0.909650,0.000000,0.896000,0.000000,0.489750,0.000000,0.708150,0.000000,0.516400,0.455950,0.000000,0.000000,0.000000,0.000000,0.000000,0.000000,0.757550,0.000000,0.798500,0.000000,0.447500,0.679550,0.000000,0.000000,0.000000,0.000000,0.000000,0.000000,0.394850,0.000000,0.000000,0.000000,0.000000,0.000000,0.000000,0.000000,0.361050,0.000000,0.000000,0.000000,0.996750,0.975950,0.905750,0.000000,0.439700,0.374700,0.710100,0.000000,0.000000,0.813450,0.000000,0.506000,0.000000,0.000000,0.000000,0.000000,0.000000,0.000000,0.000000,0.000000,0.000000,0.000000,0.000000,0.940200,0.000000,0.000000,0.000000,0.000000,0.000000,0.000000,0.000000,0.000000,0.000000,0.000000,0.000000,0.000000,0.000000,0.770550,0.000000,0.000000,0.000000,0.000000,0.816050,0.397450,0.000000,0.000000,0.000000,0.000000,0.000000,0.000000,0.855050,0.756900,0.377950,0.000000,0.000000,0.648350,0.000000,0.000000,0.425400,0.000000,0.000000,0.000000,0.000000,0.000000,0.000000,0.412400,0.000000,0.481300,0.000000,0.617150,0.000000,0.000000,0.000000,0.000000,0.000000,0.492350,0.000000,0.000000,0.000000,0.000000,0.000000,0.000000,0.478700,0.000000,0.000000,0.000000,0.000000,0.452050,0.000000,0.000000,0.000000,0.000000,0.000000,0.000000,0.540450,0.535900,0.000000,0.000000,0.819950,0.000000,0.688650,0.904450,0.751700,0.496900,0.000000,0.000000,0.000000,0.000000,0.000000,0.000000,0.000000,0.000000,0.364950,0.000000,0.436450,0.000000,0.528100,0.612600,0.000000,0.000000,0.000000,0.000000,0.470900,0.000000,0.000000,0.000000,0.980500,0.577500,0.000000,0.000000,0.000000,0.000000,0.000000,0.353250,0.630150,0.000000,0.000000,0.000000";

    #[test]
    fn forecast_matches_the_godot_fixture_for_days_0_to_400() {
        let intensities: Vec<f64> = FORECAST_INTENSITIES
            .split(',')
            .map(|value| value.parse().expect("fixture intensity"))
            .collect();
        assert_eq!(FORECAST_CONDITIONS.chars().count(), 401);
        assert_eq!(intensities.len(), 401);
        for (day, token) in FORECAST_CONDITIONS.chars().enumerate() {
            let forecast = forecast_for(day as u64, DEFAULT_WEATHER_SEED);
            let expected = match token {
                'c' => WeatherCondition::Clear,
                'r' => WeatherCondition::Rain,
                's' => WeatherCondition::Snow,
                other => panic!("bad fixture token {other} on day {day}"),
            };
            assert_eq!(forecast.condition, expected, "condition on day {day}");
            assert!(
                (forecast.intensity - intensities[day]).abs() < 1e-6,
                "intensity on day {day}: {} != {}",
                forecast.intensity,
                intensities[day]
            );
        }
    }

    /// `weather.gd::wind_for(day, 2026)` for days `0..=120`, `x,z` in m/s
    /// formatted as `%.9f`. Generated from the Godot contract and pinned so a
    /// change to either side fails loudly.
    const WIND_FIXTURE: &str = "2.913436174,0.140048131;-3.347956419,1.477906466;-4.179883003,-1.561921358;-0.149794891,3.322042227;1.004451632,-1.473722577;1.460119247,1.547812223;-1.137679696,0.983463764;-2.761488438,-3.450370789;-1.628600240,1.954085231;-0.774669826,4.464532375;-2.116024494,0.250077724;3.243595123,-0.987330735;-2.342432499,-0.821705699;-4.181692600,2.279167891;2.782176018,0.152192071;-1.321542501,0.632345736;1.768107533,-1.920618534;4.847432613,0.506541371;-1.224455237,-0.919082701;-2.762922049,0.430709481;-2.853454828,1.008347750;-1.465088964,3.220643044;-0.921255767,-1.119267225;1.367851019,0.008261988;-1.443372607,0.403609514;-1.425737977,0.901690006;0.923747480,1.376193166;-1.955028296,-0.478370309;-0.171582550,-1.296892881;2.270629644,-1.296090722;1.485413671,-1.686382771;0.957808495,-2.947639227;2.209245920,-1.515401363;-0.721717060,0.731890738;0.912869573,0.505978823;1.555351853,1.573047996;-1.474414587,2.791826010;2.883084774,2.302479982;1.815567970,-2.448991299;-2.508912802,2.068691015;1.296337485,-0.874659896;1.744157791,0.456132174;1.613958836,0.294895530;-1.348428130,-0.042805694;-1.166154265,-0.860726774;-1.095263004,0.935479283;-1.318307042,-3.439168453;0.197593227,2.002261639;3.244885206,-0.958224177;1.286261678,0.430264384;-1.175152302,0.297595263;1.394147515,0.054160420;-1.427727699,1.553267837;-2.564172983,-2.511132956;-1.748551130,2.531416178;2.249132395,-0.744448245;-1.089531898,1.032353401;0.659429908,1.393901587;-0.405463129,0.955216885;-3.110579729,-0.814116120;-1.588601470,4.613409996;-3.128596067,-2.111351013;-1.404115081,0.933145404;-3.981591463,2.662071228;-0.542369485,-1.742741942;-2.515213490,-1.736290932;2.819951534,0.100887090;-0.947807729,2.237678528;-1.975243807,0.024430508;0.936352193,-0.968311489;-3.571582317,-1.230237007;0.782448232,-1.048901677;2.056407928,-1.717557788;-2.040153265,0.821096838;0.963018060,-0.804804504;-3.448364019,0.535530746;-0.634722531,-2.850829840;-2.598691702,-1.643509865;-3.451997519,-3.012519598;2.913704634,0.801220357;-0.266771644,1.631051421;1.277527452,-0.394633561;-0.203946486,-2.482423782;1.299790859,-4.355391026;-2.401021242,0.888818383;-2.376783609,2.182583332;-1.759326339,-0.886416256;-2.028483629,2.133448124;0.943910480,0.825655043;4.051846981,0.457994789;0.102268152,4.086102962;-0.843753755,3.047797441;2.936659575,1.246198416;-1.694494724,-1.526357651;4.542610645,0.865610480;4.250349998,-0.698526680;-0.259934306,-1.706102014;2.034708500,-0.490430146;2.295807123,3.946978092;-2.524707079,-3.244081497;3.798113346,-1.068349004;-2.089231014,0.488971025;0.620783925,-2.244899511;-0.807539701,-4.934357166;1.660506248,4.716218948;1.874270797,1.671445012;-1.876503825,-0.137695715;-1.584272385,4.382653236;1.169277668,-4.861356735;-4.122132778,2.829844713;-1.403236628,0.605025351;0.182211995,4.511895180;2.023413897,-3.792535305;2.294958353,1.844352126;-3.839427710,2.889383316;0.610267222,3.660658121;0.819387257,2.841814756;-3.900803804,-0.338177800;-1.629362106,0.977026761;-0.385601431,2.396508217;-2.668544769,-1.665919065";

    #[test]
    fn wind_matches_the_godot_fixture_for_days_0_to_120() {
        let samples: Vec<&str> = WIND_FIXTURE.split(';').collect();
        assert_eq!(samples.len(), 121);
        for (day, sample) in samples.iter().enumerate() {
            let (x, z) = sample.split_once(',').expect("wind fixture pair");
            let x: f64 = x.parse().expect("wind x");
            let z: f64 = z.parse().expect("wind z");
            let wind = wind_for(day as u64, DEFAULT_WEATHER_SEED);
            assert!((wind.x - x).abs() < 1e-6, "wind x on day {day}");
            assert!((wind.z - z).abs() < 1e-6, "wind z on day {day}");
        }
        let seed_7 = wind_for(7, 7);
        assert!((seed_7.x - 1.651_424_050).abs() < 1e-6);
        assert!((seed_7.z - -1.873_404_622).abs() < 1e-6);
        let seed_8 = wind_for(7, 8);
        assert!((seed_8.x - 2.347_737_074).abs() < 1e-6);
        assert!((seed_8.z - -1.551_833_630).abs() < 1e-6);
        let day_45_seed_7 = wind_for(45, 7);
        assert!((day_45_seed_7.x - 1.472_331_166).abs() < 1e-6);
        assert!((day_45_seed_7.z - 2.077_829_123).abs() < 1e-6);
    }

    #[test]
    fn wind_is_deterministic_bounded_and_season_day_seed_sensitive() {
        let first: Vec<WindVector> = (0..120).map(|day| wind_for(day, 7)).collect();
        let second: Vec<WindVector> = (0..120).map(|day| wind_for(day, 7)).collect();
        assert_eq!(first, second);
        for day in 0..120 {
            let wind = wind_for(day, DEFAULT_WEATHER_SEED);
            assert!(wind.speed() >= WIND_MIN_FRACTION * WIND_MAX_SPEED_MPS * 0.75 - 1e-9);
            assert!(wind.speed() <= WIND_MAX_SPEED_MPS + 1e-9);
        }
        let spring = wind_vector(7, Season::Spring, DEFAULT_WEATHER_SEED);
        let summer = wind_vector(7, Season::Summer, DEFAULT_WEATHER_SEED);
        let winter = wind_vector(7, Season::Winter, DEFAULT_WEATHER_SEED);
        assert!((spring.x - summer.x).abs() > 1e-6);
        assert!((spring.z - winter.z).abs() > 1e-6);
        assert!(
            (spring.x - wind_for(8, DEFAULT_WEATHER_SEED).x).abs() > 1e-6
                || (spring.z - wind_for(8, DEFAULT_WEATHER_SEED).z).abs() > 1e-6
        );
        assert!(
            (spring.x - wind_for(7, DEFAULT_WEATHER_SEED + 1).x).abs() > 1e-6
                || (spring.z - wind_for(7, DEFAULT_WEATHER_SEED + 1).z).abs() > 1e-6
        );
    }

    #[test]
    fn known_days_are_pinned() {
        let rain = forecast_for(0, DEFAULT_WEATHER_SEED);
        assert_eq!(rain.season, Season::Spring);
        assert_eq!(rain.condition, WeatherCondition::Rain);
        assert!((rain.intensity - 0.660_05).abs() < 1e-6);
        // Day 120 opens summer again, and the calendar never drifts.
        assert_eq!(season_for(119), Season::Winter);
        assert_eq!(season_for(120), Season::Spring);
        assert_eq!(day_for_seconds(0.0), 0);
        assert_eq!(day_for_seconds(59.9), 0);
        assert_eq!(day_for_seconds(60.0), 1);
        assert_eq!(day_for_seconds(-4.0), 0);
        assert_eq!(day_for_seconds(f64::NAN), 0);
    }

    #[test]
    fn rain_and_snow_slow_construction_with_clamped_bounds() {
        let rain = WeatherModifiers::for_forecast(
            WeatherForecast {
                day: 0,
                season: Season::Spring,
                condition: WeatherCondition::Rain,
                intensity: 0.8,
            },
            true,
        );
        assert_eq!(rain.construction_speed, RAIN_BUILD_SPEED);
        assert_eq!(rain.heating_demand, NEUTRAL_HEATING_FACTOR);
        let snow = WeatherModifiers::for_forecast(
            WeatherForecast {
                day: 0,
                season: Season::Winter,
                condition: WeatherCondition::Snow,
                intensity: 0.8,
            },
            true,
        );
        assert_eq!(snow.construction_speed, SNOW_BUILD_SPEED);
        for condition in WeatherCondition::ALL {
            let speed = construction_speed_for(condition);
            assert!((MIN_BUILD_SPEED..=MAX_BUILD_SPEED).contains(&speed));
        }
        assert_eq!(construction_speed_for(WeatherCondition::Clear), 1.0);
    }

    #[test]
    fn winter_raises_heating_demand_only() {
        let winter = WeatherModifiers::for_forecast(
            WeatherForecast {
                day: 90,
                season: Season::Winter,
                condition: WeatherCondition::Clear,
                intensity: 0.0,
            },
            true,
        );
        assert_eq!(winter.heating_demand, WINTER_HEATING_FACTOR);
        assert_eq!(winter.construction_speed, 1.0);
        for season in [Season::Spring, Season::Summer, Season::Autumn] {
            assert_eq!(heating_demand_for(season), NEUTRAL_HEATING_FACTOR);
        }
    }

    #[test]
    fn disabled_weather_is_exactly_neutral() {
        let neutral = WeatherModifiers::neutral();
        for day in [0_u64, 17, 90, 250] {
            let modifiers = modifiers_for(day, DEFAULT_WEATHER_SEED, false);
            assert!(!modifiers.enabled);
            assert_eq!(modifiers.construction_speed, 1.0);
            assert_eq!(modifiers.heating_demand, 1.0);
            // The forecast is still reported so the HUD can name the day.
            assert_eq!(
                modifiers.condition,
                forecast_for(day, DEFAULT_WEATHER_SEED).condition
            );
        }
        assert_eq!(neutral.construction_speed, 1.0);
        assert_eq!(neutral.heating_demand, 1.0);
    }

    #[test]
    fn modifiers_are_deterministic_over_30_days() {
        let first: Vec<WeatherModifiers> = (0..30).map(|day| modifiers_for(day, 7, true)).collect();
        let second: Vec<WeatherModifiers> =
            (0..30).map(|day| modifiers_for(day, 7, true)).collect();
        assert_eq!(first, second);
        // Same day, different seed: at least one day differs somewhere.
        let other: Vec<WeatherModifiers> = (0..30).map(|day| modifiers_for(day, 8, true)).collect();
        assert_ne!(first, other);
        // Every day is within the supported modifier bounds.
        for modifiers in first {
            assert!((MIN_BUILD_SPEED..=MAX_BUILD_SPEED).contains(&modifiers.construction_speed));
            assert!((1.0..=WINTER_HEATING_FACTOR).contains(&modifiers.heating_demand));
        }
    }
}
