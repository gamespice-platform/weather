@tool
extends EditorPlugin

## Editor entry point for GameSpice Weather. Registers the node types only.
##
## No autoloads: a client drawing weather and a server that only runs its schedule are two
## nodes in one process, and a global would make them one.


func _enter_tree() -> void:
	add_custom_type("GSWeather", "Node3D", load("res://addons/gs_weather/runtime/gs_weather.gd"), null)
	add_custom_type("GSSnowCover", "Node3D", load("res://addons/gs_weather/runtime/gs_snow_cover.gd"), null)
	add_custom_type("GSWindSound", "Node", load("res://addons/gs_weather/runtime/gs_wind_sound.gd"), null)


func _exit_tree() -> void:
	remove_custom_type("GSWindSound")
	remove_custom_type("GSSnowCover")
	remove_custom_type("GSWeather")
