extends RefCounted

## GameSpice Weather's API level. The rule for bumping it is on [GSAddonApi].
##
## LEVEL rises by one for anything a game could call that did not exist before. OLDEST is
## raised to LEVEL when something a game could have called is removed or changes meaning,
## because every pack built before that no longer compiles against this addon.

# 1: GSWeatherDoc, GSWeatherSchedule, GSWeatherConfig and the GSWeather node.
# 2: GSWeather.fade_in.
# 3: GSWeatherRandom, GSSnowCover and GSWindSound.
# 4: GSWeather.set_time_of_day and rebind_sky, and the overcast sky.
# 4: GSWeatherClimate, and the &"map" kind with its climate argument.
const LEVEL := 4
const OLDEST := 1
