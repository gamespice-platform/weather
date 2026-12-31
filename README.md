[![Weather - GameSpice addon](https://raw.githubusercontent.com/gamespice-platform/weather/main/docs/banner.png)](https://moddingcommunity.com/a/104-gs-weather)

Everyday weather for Godot games: snow, rain, thunderstorms, wind and fog, described per map as a document, so any game gets them by adding a node.

Requires Godot 4.7+.

A GameSpice addon, MIT, built with Claude Code. `examples/weather_selftest.tscn` is the headless test and `examples/weather_demo.tscn` shows it. A few games in [Zee's Games](https://zeesgames.com) put weather on their maps with it, on live servers built from GameSpice addons. Bug reports go to the [issue tracker](https://github.com/gamespice-platform/weather/issues).

## In game

Captured in [Fatal Contact](https://github.com/zees-games/game-fatal-contact) on its `dm_atrium` map.

| Rain | Thunderstorm |
| --- | --- |
| ![Rain](https://raw.githubusercontent.com/gamespice-platform/weather/main/docs/media/rain.gif) | ![Thunderstorm](https://raw.githubusercontent.com/gamespice-platform/weather/main/docs/media/storm.gif) |
| **Snow** | **Blizzard** |
| ![Snow](https://raw.githubusercontent.com/gamespice-platform/weather/main/docs/media/snow.gif) | ![Blizzard](https://raw.githubusercontent.com/gamespice-platform/weather/main/docs/media/blizzard.gif) |
| **Fog** | **Clear** |
| ![Fog](https://raw.githubusercontent.com/gamespice-platform/weather/main/docs/media/fog.gif) | ![Clear](https://raw.githubusercontent.com/gamespice-platform/weather/main/docs/media/clear.jpg) |

Lying snow builds up on open ground:

![Snow cover](https://raw.githubusercontent.com/gamespice-platform/weather/main/docs/media/snowcover.jpg)

## What it does

| Feature | State |
| --- | --- |
| Weather per map as a document: precipitation, fog, wind, thunder, ambience | Works |
| Bad document refused, naming the key (`GSResult`) | Works |
| Lightning and thunder signals for your sound, light and shake | Works |
| Lightning without network traffic: clients share the seed and the match clock | Works |
| Wind vector for foliage, flags and smoke | Works |
| Precipitation drawing, volumes included | Works, needs GameSpice FX (optional) |
| Seeded random weather: clear, rain, storm, snow, blizzard, fog | Works |
| Snow that builds up on any map's open ground and roofs, not indoors | Works, in every renderer |
| Soft synthesized wind sound that follows the wind speed | Works |
| Fog written onto the world environment | Works, needs GameSpice Lighting (optional) |
| Accessibility: `allow_flashes`, `flash_scale`, `min_thunder_interval` | Works |

## Install / Getting started

1. Get [Godot 4.7+](https://godotengine.org/download).
2. Either use [GameSpice Bootstrap](https://github.com/gamespice-platform/bootstrap), which clones every project and links the addons, or copy `addons/gs_weather/` and [GameSpice Core](https://github.com/gamespice-platform/core)'s `addons/gs_core/` into your project, install [GameSpice Sim](https://github.com/gamespice-platform/sim) and enable gs-weather in *Project > Project Settings > Plugins*.

| Addon | Needed? | What it adds |
| --- | --- | --- |
| GameSpice Core | Required | Config and results. |
| [GameSpice FX](https://github.com/gamespice-platform/fx) (API level 5 or newer) | Optional | Draws the precipitation, volumes included. |
| [GameSpice Lighting](https://github.com/gamespice-platform/lighting) (API level 6 or newer) | Optional | Writes the fog onto the world's environment. |
| [GameSpice Sim](https://github.com/gamespice-platform/sim) (API level 132 or newer) | Required | Runs the weather's frame work, the snow cover and the wind sound, including both bakes; there is no script version. |

A dedicated server without FX and Lighting still parses documents, runs the lightning schedule and emits the signals.

```bash
git clone https://github.com/gamespice-platform/weather
cp -r weather/addons/gs_weather your-project/addons/   # then enable the plugin; copy gs_core too and install GameSpice Sim
```

## Use

```gdscript
var weather := GSWeather.new()
add_child(weather)
var res := weather.apply(map_document["weather"])      # a GSResult; a bad document is refused and names the key
weather.lightning.connect(func(strike, level): ...)     # add a sound, a light, a shake
weather.thunder.connect(func(sound, strike, metres, loudness): audio.play(sound, loudness))
weather.ambience_changed.connect(func(ids): ...)        # {"loop": id, "wind": id}: start your own loops

# once a frame, with the camera and the clock every client shares:
weather.advance(delta, camera.global_position, match_time_seconds)
var wind: Vector3 = weather.wind()                      # for foliage, flags, smoke
```

Random weather, lying snow and wind sound:

```gdscript
var doc := GSWeatherRandom.roll(match_seed, &"random", 1.0)   # the same document on every peer
weather.apply(doc)

var snow := GSSnowCover.new()
add_child(snow)
snow.attach(map_root)                                         # once the map is in the tree
snow.set_rate(GSWeatherRandom.snow_rate(doc))                 # above 0 it settles, below 0 it melts
snow.clear()                                                  # the map is as it was

var wind := GSWindSound.new()
add_child(wind)
wind.set_speed(weather.wind().length())                       # as often as you like; silent in light wind
```

A document (every section optional, unknown keys refused, distances in metres):

```json
{
  "seed": 1234,
  "precipitation": {"kind": "rain", "density": 1.2, "colour": "#c8d8ff", "volumes": [{"min": [-40, 0, -40], "max": [40, 30, 40]}]},
  "fog": {"colour": [0.5, 0.55, 0.62], "start": 8, "end": 120, "max_density": 0.9},
  "wind": {"vector": [3, 0, 1], "gust": 0.8, "gust_period": 9},
  "thunder": {"mean_interval": 14, "chance": 0.8, "centre": [0, 0, 0], "min_distance": 80, "max_distance": 900,
              "height": 220, "flash": {"sky": 1.6, "ambient": 0.8, "duration": 0.45}, "bolt": true},
  "ambience": {"loop": "amb_rain", "wind": "amb_wind", "thunder": ["thunder_a", "thunder_b"]}
}
```

## Overcast sky, time of day and darkness

Rain, storm, snow and fog documents draw a cloudy sky: the sun and its shadows fade out, baked sun shadows flatten, and `clear()` puts the map's own light back. `set_time_of_day(hour, cycle_sec, level)` turns the same light into dawn, dusk or night. `GSSkyRules` gives a game the server cvars for it:

| Cvar | Default | Meaning |
| --- | --- | --- |
| `sv_time_of_day` | `map` | `map`, `dawn`, `day`, `dusk`, `night` or an hour 0 to 24 |
| `sv_time_cycle_sec` | 0 | Real seconds for 24 hours; 0 stands still |
| `sv_light_level` | 1 | The whole level's brightness, 0.1 to 2 |

The server calls `rules.bind_cvars(add_cvar, flags)`, a client `rules.follow_cvars(link)` and `rules.drive(weather, seconds)`. The drawing is Rust (`GSSimSkyLight`, gs-sim API 229); an older gs-sim draws the map's own light.

## Lightning without network traffic

Strikes are a pure function of the document's seed and the shared match time you pass to `advance()`. Every client agrees on when and where, a late joiner sees the same storm, and a replay can seek. Thunder arrives later by distance, per listener. See [docs/design.md](docs/design.md#lightning-in-sync-without-networking).

## Accessibility

| Setting | Default | Meaning |
| --- | --- | --- |
| `GSWeatherConfig.allow_flashes` | true | Turn lightning flashes off. |
| `GSWeatherConfig.flash_scale` | 1.0 | Scale flash brightness, down to 0. |
| `GSWeatherConfig.min_thunder_interval` | 3.0 | Shortest thunder `mean_interval` a document may ask for. Default 3 s, any value; 0 is no floor. Negative is refused. |

To keep to the guidance of no more than three general flashes per second, by default a document with a `mean_interval` under 3 seconds is refused. That is an accessibility default, not a limit: an operator who lowers `min_thunder_interval` gets the faster storm, with a warning logged each time one is applied. There is no upper limit on the interval.

## Try it

Run `examples/weather_demo.tscn` (add `-- --mode rain`; keys 1 to 7 switch the weather) to see it, and `examples/weather_selftest.tscn` and `examples/snow_wind_selftest.tscn` headless with Godot for the tests.

## Used by

### Zee's Games

Zee's Games is a collection of games I made on GameSpice, for demonstration and for fun. They show what the platform can do, and they run on live servers you can join. Anybody can create games on GameSpice, and each addon is its own repository and can be used separately from the games and from the rest of GameSpice.

These games vendor this addon:

- [Murder Mystery](https://zeesgames.com/murder-mystery) - per-map weather documents
- [Wipeout](https://zeesgames.com/wipeout) - the weather view over the course
- [Dangerous Delivery](https://zeesgames.com/dangerous-delivery) - weather documents and the client weather state
- [Fatal Contact](https://github.com/zees-games/game-fatal-contact) - `sv_weather` and `sv_time_of_day` on every map, snow cover and wind sound
- [Zombie Zone](https://github.com/zees-games/game-zombie-zone) - weather on its maps

The whole collection is at [zeesgames.com](https://zeesgames.com).

## Documentation

- [`docs/design.md`](docs/design.md): Everyday weather as a document: precipitation, fog, wind, thunder and the sound ids that go with them.

## Status

GameSpice is still a big work in progress and in active development. A lot of it works, but it is not ready yet.

GameSpice and the games built on it are now over 1.5 million lines of code as a whole. There is a lot to it, and that is a big part of why things take time. It is developed by one person right now, [gamemann](https://github.com/gamemann).

Expect rough edges and breaking changes. No dates are promised. Report problems on the [issue tracker](https://github.com/gamespice-platform/weather/issues).

## Licence

MIT licence, see [LICENSE](LICENSE). The only closed part of the [**GameSpice**](https://gamespice.net) platform is the web back end; you can use your own instead of GameSpice's.
