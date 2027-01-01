extends RefCounted

## GameSpice Weather's API level. The rule for bumping it is on [GSAddonApi].
##
## LEVEL rises by one for anything a game could call that did not exist before. OLDEST is
## raised to LEVEL when something a game could have called is removed or changes meaning,
## because every pack built before that no longer compiles against this addon.

# 1: GSWeatherDoc, GSWeatherSchedule, GSWeatherConfig and the GSWeather node. 2: GSWeather.fade_in.
# 3: GSWeatherRandom, GSSnowCover and GSWindSound.
# 4: The overcast sky with GSWeather.set_time_of_day and rebind_sky, GSSkyRules, GSWeatherClimate and the &"map" kind.
# 6: Gone with the move into GameSpice Sim (needs 1129): the class GSWeatherBolt.
const LEVEL := 6
const OLDEST := 6
