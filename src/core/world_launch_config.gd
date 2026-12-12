extends Node

const DEMO_INDEX_PATH := "res://assets/demo_world/region_index.json"

var next_index_path := DEMO_INDEX_PATH


func consume_index_path() -> String:
	var selected_path := next_index_path
	next_index_path = DEMO_INDEX_PATH
	return selected_path
