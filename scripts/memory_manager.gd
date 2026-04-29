# memory_manager.gd
extends Node

signal knowledge_updated(category: String, key: String)

const MEMORY_DIR = "user://memory/"
const DIARY_DIR = "user://diaries/"
const SHORT_TERM_FILE = "user://memory/short_term.json"
const KNOWLEDGE_FILE = "user://memory/knowledge.json"
const PERSONALITY_FILE = "user://memory/personality.json"
const ONGOING_EVENTS_FILE = "user://memory/ongoing_events.json"

var short_term_memories: Array[String] = []
var knowledge_base: Dictionary = {}
var personality_snapshot: Dictionary = {}
var ongoing_events: Array[Dictionary] = []

func _ready():
	_ensure_directory(MEMORY_DIR)
	_ensure_directory(DIARY_DIR)
	_load_all_memories()
	_load_ongoing_events()

func _ensure_directory(path: String):
	DirAccess.make_dir_recursive_absolute(path)

func _load_all_memories():
	var raw_short = _load_json_array(SHORT_TERM_FILE)
	short_term_memories.clear()
	for item in raw_short:
		if item is String:
			short_term_memories.append(item)
	knowledge_base = _load_json_dict(KNOWLEDGE_FILE)
	personality_snapshot = _load_json_dict(PERSONALITY_FILE)

func _load_json_array(file_path: String) -> Array:
	if FileAccess.file_exists(file_path):
		var file = FileAccess.open(file_path, FileAccess.READ)
		var content = file.get_as_text()
		file.close()
		var json = JSON.new()
		if json.parse(content) == OK and json.data is Array:
			return json.data
	return []

func _load_json_dict(file_path: String) -> Dictionary:
	if FileAccess.file_exists(file_path):
		var file = FileAccess.open(file_path, FileAccess.READ)
		var content = file.get_as_text()
		file.close()
		var json = JSON.new()
		if json.parse(content) == OK and json.data is Dictionary:
			return json.data
	return {}

func _save_json(file_path: String, data):
	var file = FileAccess.open(file_path, FileAccess.WRITE)
	file.store_string(JSON.stringify(data))
	file.close()

# --- 短期记忆 ---
func add_short_term_memory(entry: String):
	short_term_memories.append(entry)
	while short_term_memories.size() > 5:
		short_term_memories.pop_front()
	_save_json(SHORT_TERM_FILE, short_term_memories)

func get_short_term_context() -> String:
	if short_term_memories.is_empty():
		return ""
	var text = "以下是最近几天发生的事情：\n"
	for entry in short_term_memories:
		text += "- " + entry + "\n"
	return text

# --- 知识库 ---
func add_knowledge(category: String, key: String, value: String, importance: int = 1):
	if not knowledge_base.has(category):
		knowledge_base[category] = []
	var entries = knowledge_base[category] as Array
	for i in range(entries.size()):
		if entries[i]["key"] == key:
			entries[i]["value"] = value
			entries[i]["importance"] = importance
			_save_json(KNOWLEDGE_FILE, knowledge_base)
			knowledge_updated.emit(category, key)
			return
	entries.append({"key": key, "value": value, "importance": importance})
	_save_json(KNOWLEDGE_FILE, knowledge_base)
	knowledge_updated.emit(category, key)

func get_knowledge_context(categories: Array[String] = [], max_entries: int = 5) -> String:
	var entries_to_include = []
	for category in knowledge_base.keys():
		if categories.is_empty() or category in categories:
			for entry in knowledge_base[category]:
				entries_to_include.append({
					"category": category, "key": entry["key"],
					"value": entry["value"], "importance": entry["importance"]
				})
	entries_to_include.sort_custom(func(a, b): return a["importance"] > b["importance"])
	if entries_to_include.size() > max_entries:
		entries_to_include = entries_to_include.slice(0, max_entries)
	if entries_to_include.is_empty():
		return ""
	var result = "以下是你已知的重要信息：\n"
	for entry in entries_to_include:
		match entry["category"]:
			"约定": result += "- 约定：" + entry["key"] + "（" + entry["value"] + "）\n"
			"用户事实": result += "- 关于哥哥：" + entry["key"] + "：" + entry["value"] + "\n"
			"关系里程碑": result += "- 里程碑：" + entry["key"] + "（" + entry["value"] + "）\n"
			"情感锚点": result += "- 重要记忆：" + entry["key"] + "：" + entry["value"] + "\n"
	return result

# --- 日记/触动记录 ---
func save_diary(date: String, content: String, write_time: String):
	var diary = {"date": date, "content": content, "write_time": write_time}
	var file_name = DIARY_DIR + "diary_" + date.replace("月","_").replace("日","") + ".json"
	_save_json(file_name, diary)

@warning_ignore("unused_parameter")
func get_recent_diaries(count: int = 2) -> Array:
	var diaries: Array = []
	var dir = DirAccess.open(DIARY_DIR)
	if dir:
		dir.list_dir_begin()
		var file_name = dir.get_next()
		while file_name != "":
			if file_name.ends_with(".json"):
				var data = _load_json_dict(DIARY_DIR + file_name)
				if not data.is_empty(): diaries.append(data)
			file_name = dir.get_next()
		dir.list_dir_end()
	return diaries

func get_diary_context(count: int = 1) -> String:
	var diaries = get_recent_diaries(count)
	if diaries.is_empty(): return ""
	var text = "最近的记录：\n"
	for diary in diaries:
		text += diary["content"] + "\n"
	return text

# --- 人格快照 ---
func save_personality_snapshot(traits: Dictionary, dimensions: Dictionary):
	personality_snapshot = {"traits": traits, "dimensions": dimensions}
	_save_json(PERSONALITY_FILE, personality_snapshot)

func get_personality_context() -> String:
	# 现在由 DimensionEngine.build_dimension_context() 负责，这个方法可留空或移除
	return ""

# ===================== 进行中事件追踪 =====================

func _load_ongoing_events():
	ongoing_events.clear()
	var raw = _load_json_array(ONGOING_EVENTS_FILE)
	for item in raw:
		if item is Dictionary:
			ongoing_events.append(item)

func _save_ongoing_events():
	_save_json(ONGOING_EVENTS_FILE, ongoing_events)

func add_ongoing_event(thread_summary: String, fragment_summary: String, hook: String, timestamp: String = "") -> String:
	# 去重：检查是否已有相同 thread_summary 的事件
	for evt in ongoing_events:
		if evt["thread_summary"] == thread_summary:
			evt["last_hook"] = hook
			if not fragment_summary.is_empty():
				var fragments: Array = evt["fragments"]
				fragments.append({"session": fragments.size(), "summary": fragment_summary, "timestamp": timestamp})
			_save_ongoing_events()
			return evt["event_id"]

	var event_id = "evt_" + str(Time.get_unix_time_from_system()) + "_" + str(randi())
	var event: Dictionary = {
		"event_id": event_id,
		"thread_summary": thread_summary,
		"fragments": [],
		"last_hook": hook,
		"created_at": timestamp if timestamp != "" else "unknown",
		"last_updated": timestamp if timestamp != "" else "unknown"
	}
	if not fragment_summary.is_empty():
		event["fragments"].append({"session": 0, "summary": fragment_summary, "timestamp": timestamp})
	ongoing_events.append(event)
	_save_ongoing_events()
	return event_id

func append_fragment_to_event(event_id: String, summary: String, timestamp: String = "") -> bool:
	for event in ongoing_events:
		if event["event_id"] == event_id:
			var fragments: Array = event["fragments"]
			var session = fragments.size()
			fragments.append({"session": session, "summary": summary, "timestamp": timestamp})
			event["last_updated"] = timestamp if timestamp != "" else event.get("last_updated", "")
			_save_ongoing_events()
			return true
	return false

func complete_ongoing_event(event_id: String) -> Dictionary:
	for i in range(ongoing_events.size()):
		if ongoing_events[i]["event_id"] == event_id:
			var completed = ongoing_events[i].duplicate(true)
			ongoing_events.remove_at(i)
			_save_ongoing_events()
			return completed
	return {}

func find_ongoing_event_by_summary(partial_summary: String) -> Array[Dictionary]:
	var matches: Array[Dictionary] = []
	for event in ongoing_events:
		if event["thread_summary"].to_lower().find(partial_summary.to_lower()) != -1:
			matches.append(event)
	return matches

func get_ongoing_hooks() -> Array[String]:
	var hooks: Array[String] = []
	for event in ongoing_events:
		if not event["last_hook"].is_empty():
			hooks.append(event["last_hook"])
	return hooks
