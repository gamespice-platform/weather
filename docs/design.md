<p align="right"><a href="../README.md">← Back to README</a></p>

# Design

## What this is, and what it is not

Everyday weather as a document: precipitation, fog, wind, thunder and the sound ids that go with them. A map carries one document; a game adds a `GSWeather` node, applies it and calls `advance()` once a frame.

It is **not** the intense events (those stay in `natural-disasters`, which can later build on this), not the simulation (grip on a wet road, a blown-off hat are the game's, which reads `wind()` and the signals), and not art or sound (it names sound ids and plays none).

## The document

One dictionary, every section optional, unknown keys refused at every level (see `GSWeatherDoc`). A section that is absent means "this map has none", which is not a section of zeros. Distances are metres.

| Section | Becomes |
| --- | --- |
| `precipitation` | handed to gs-fx's `GSFxWeather` (volumes and all), with the steady wind folded in |
| `fog` | written onto the world's `Environment` through GameSpice Lighting |
| `wind` | `GSWeather.wind()` and `GSWeatherSchedule.wind_at()`: a vector plus gusts, for other systems to read |
| `thunder` | the lightning schedule, the flash, an optional bolt, and thunder delayed by distance |
| `ambience` | sound ids, emitted as signals, never played |

The precipitation section is validated by this addon's own parser, which repeats gs-fx's rules instead of calling it, on purpose: a server without gs-fx must accept or refuse exactly what a client with it does, or a map would load on one and not the other. The suite parses the handoff with gs-fx's parser when it is installed, which is what keeps the copy honest.

## Lightning in sync without networking

The obvious design is a server that decides "lightning now" and tells everyone. It costs a message per strike, arrives at a different moment for each client, is simply lost for a client that joins mid-storm, and cannot be scrubbed in a replay or by a spectator.

Here nothing is sent. The strikes are a **pure function of the document's seed and a time every client already shares**, which a game feeds into `advance(delta, camera, match_time)` (the server tick over the tick rate, or GameSpice Match's elapsed time). Each client works out for itself that there is a strike at 41.37 s, 312 m north-east of the centre. Two clients that agree on the time agree on the storm; a late joiner sees the same storm from its first frame; a replay seek is a different `t`.

How it stays a function: time is cut into slots of `mean_interval` seconds. Slot `n` holds at most one strike, present with probability `chance`, placed 25% to 75% of the way through its slot, at an angle and distance from the document's centre. Every draw is an indexed draw of GameSpice Core's `GSRandomStream` (`unit_at(index)`), which advances nothing, so asking about slot 9000 first changes nothing about slot 0. A countdown scheduler ("wait a random time, strike, repeat") cannot be asked about the middle of a match without simulating the start, and it has the family's latch failure: one missed tick and it never fires again. A slot has no state to lose.

The strike has a place in the world, not on the screen, so the same strike is seen from where each player stands. The flash is the same moment for everyone and dims with distance. **Thunder is the flash time plus distance over the speed of sound, per listener**: the player at the strike hears it at once, the one 600 m away two seconds later. `thunders_between(listener, t0, t1)` looks back far enough to find the strikes whose flash was earlier than the window.

What the node does about time: the first `advance` only records it (a late joiner is not handed thirty seconds of thunder), a step of more than `MAX_STEP` (5 s) or backwards (a seek) skips events, and a negative `match_time` means the node's own clock, right for single player and wrong for anything that must agree. The tick rate and float precision of the shared time are the game's: two clients disagreeing by a frame disagree by a frame of flash.

## The flash rate is guaranteed by construction

Lightning is a full-screen brightness change, and the accepted guidance is no more than three general flashes in any one second. By default the document refuses `mean_interval` under 3 s (`GSWeatherConfig.min_thunder_interval`; an operator may lower it, and a faster storm is then logged as a warning, so the guarantee below holds only at the default floor), and the middle-half placement means consecutive strikes are at least half an interval apart (1.5 s), each with a double flicker 0.14 s after the first. The suite samples the fastest storm over five minutes and counts rising edges in every second. On top of that `GSWeatherConfig.allow_flashes` and `flash_scale` are player settings that reach zero; the `lightning` signal still fires so a game can keep its own feedback.

## Optional addons, by path and level

gs-fx and gs-lighting are optional. A script that names `GSFxWeather` or `GSLightRig` fails to parse in a build without them, and that failure takes the whole file with it. So neither is named: `GSWeather` asks `GSAddonApi.build_level("gs_fx") >= 5` and `("gs_lighting") >= 6`, loads the script by path, and talks to it with `new()`, `call()`, `set()` and `connect()`. This also keeps gs-ci from deriving a hard requirement on them.

Without gs-fx the precipitation is kept in the document and not drawn. Without gs-lighting the fog is written by `_apply_fog_plain`, which sets the same eight `Environment` fields; the suite compares the two paths field by field.

## Fog belongs to the lighting

There is exactly one `WorldEnvironment` in a world and it is the lighting's. Weather therefore never builds one: it writes onto the `Environment` it finds (`environment_ref`, else the viewport's) through `GSLightRig.apply_fog(env, doc, metres_per_unit)`, the same function that writes a map's own fog (added for this, GameSpice Lighting API level 6, and `environment()` now calls it). That keeps one opinion on what the numbers mean: the fog's own maximum density rather than 1.0, the sky left unfogged, depth rather than volumetric.

The map's own fog fields are snapshotted before weather writes and put back by `clear()` or by replacing the document, so weather is something a map has for a while, not a one-way edit. With no environment anywhere the fog waits (and says so in `describe()`); it never creates one.

`fade_in` (seconds, default 0 = at once; API level 2) brings a new document in gradually: the fog's density rises from the map's own (the snapshot) to the document's, and the precipitation's `density_scale` rises in tenths, since each step rebuilds gs-fx's particles. A game whose weather changes mid-match sets it so rain and fog do not pop on in one frame.

**Fog is not in the quality tier or the player settings.** It is the world's atmosphere and how far anyone can see, so a setting that turns it off is an advantage and a different match for that player. Quality OFF drops precipitation, flashes and bolts only.

## The flash

A flash adds `level * flash_sky` to `background_energy_multiplier` and `level * flash_ambient` to `ambient_light_energy` over a base captured when the flash begins, and writes the base back when it ends. It is a bump over a base rather than a multiplier of the current value, so a frame that runs twice cannot stack and a day cycle changing the base mid-flash is the only thing it fights (and a flash is under half a second). A visible bolt (a jagged ribbon from the cloud to the strike point, two branches, additive, no fog) is drawn at the HIGH tier on a machine that can render; its shape is deterministic in the seed and the slot, its facing is per client.

## Random weather is a roll, not a state

`GSWeatherRandom.roll(seed, kind, intensity)` draws a whole document by index from `GSRandomStream`, so a server sends a seed and a kind and every peer has the same weather. The wind (speed, bearing, gust) is always in it, and `with_wind` puts an operator's own values over the roll. Whether a match changes its weather, and when, is the game's.

## Snow that lies

A map is any converted BSP or scene, with its own materials, and nobody will author snow on it. So the snow is geometry of its own: `GSSnowCover.attach` reads the map's meshes, finds the triangles that face up and that the sky reaches, and draws copies of them a little above the map. Nothing of the map is written, so `clear()` is freeing the pieces.

| Choice | Why |
| --- | --- |
| Copied triangles, not a `material_overlay` or `next_pass` | An overlay draws the whole map twice, walls and rooms included, and has to write on every map node; the copies are the open ground only, in chunks that cull |
| A top-down height field for "can the sky see it" | One bake answers triangle by triangle at load and texel by texel in the shader, so a roof's shadow line is not a triangle edge |
| An `R` float texture and one spatial shader | No depth or screen texture and no compute, so Compatibility (the web) draws the same thing |
| Depth is one uniform | Building up costs one parameter write now and then, and nothing when it is full |
| Slices of a few milliseconds | The bake is a map's whole triangle count; it runs beside the first seconds of play without a long frame |

A node with the `gs_snow_skip` meta (`GSSnowCover.SKIP`) is left out. The height field is public (`height_texture`, `height_area`, `height_cell`) for anything else that needs to know what is under a roof.

Puddles are the same pick in another look: set `cover_shader` to `gs_puddle_cover.gdshader` before `attach()` and `depth` to how much water there is (level 5). The shader places the water by the noise of gs-sim's `GSSimPuddles` (slow and splash), so the two change together.

Both bakes (this and the wind loop) and every frame step are in GameSpice Sim (`GSSimSnowBake`, `GSSimWindLoop`, `GSSimSnowCover`, `GSSimWindSound`, `GSSimWeather`): 64 bit scalars, 32 bit storage, the same bits on every machine. There is no script version; without the library no snow or wind sound is made.

## The wind is synthesized

A recorded loop repeats, and a repeated whistle is what makes wind annoying. `GSWindSound` makes 16 bit noise once, through gentle low-pass filters with the rumble taken out, and cross-fades its tail into its head. Speed moves volume and a little pitch, both eased; below a light breeze the player is stopped. No streaming generator is used: those underrun in single-threaded web builds.

## Nothing in `_process`

As with GameSpice FX: the game calls `advance()`. The node has no `_process`, so a server that wants only the schedule calls it at its own rate and a client calls it from its camera code. `GSSnowCover` and `GSWindSound` are client nodes that do ease by themselves, and switch their `_process` off when nothing is changing.

## Adopting it in a game with its own weather

A game that already decides its weather per zone (rain, snow, storm, wind, as a pure function of seed, zone and tick, because grip and pay depend on it) keeps that function. It converts the result into a document per sky and applies it when the sky changes. mg-dangerous-delivery is the worked example (`DdWeather.doc_for`, `DdClient._set_weather`):

1. Add one `GSWeather` node on the client, never the server (the server has no camera and nothing to draw; grip is read from the game's own function).
2. Write `doc_for(weather) -> Dictionary`: `precipitation` from the sky (`kind` rain or snow, `density` doubled in a storm), `wind` when the wind is up, an empty dictionary for a clear sky. Fog stays the game's if it eases with its light.
3. When the sky changes call `clear()` for an empty document and `apply(doc)` otherwise. Do not apply every frame.
4. Call `advance(delta, camera.global_position)` once a frame from the camera code, so the drops follow the player rather than the mountain.
5. Keep grip, damage and pay in the game: a slippery road is `weather["sky"] == RAIN` in the simulation, drops are only the picture of it. If the picture and the number disagree the player will not forgive either.
6. Sound, spray under the wheels and wet-road looks are the game's (GameSpice Audio, GameSpice Vehicle's `GSVehicleSpray`); the document carries the sound ids if the game wants to read them.

A second game with a zone draw does the same; if two want a transition between skies, add the `blend` field here rather than a game-side crossfade.

## Things deliberately not here

- **Simulation.** No grip, no damage, no wind force on bodies. `wind()` and the signals are the interface.
- **Sound.** Ids out, a game plays them through gs-audio. The loop's fade near a precipitation volume is `ambience_inside_changed`.
- **Networking of any kind.** That is the point.
- **Gusts in the particles.** GameSpice FX takes one steady wind. If it grows a per-frame wind uniform this node can feed `wind()` into it.
- **Transitions between weathers** (clear to storm over a minute). A game that wants one applies a sequence of documents or, better, asks for a `blend` field here when two games need it.
- **Dynamic lights.** The flash is ambient and sky, not a light at the bolt; no consumer has asked.
