# memory_manager.gd
# MemoryManager - 记忆系统管理器（Autoload 单例）
# 负责四层记忆的存储、更新与检索
extends Node

# ============================================================================
# 信号定义
# ============================================================================
signal knowledge_updated(category: String, key: String)

# ============================================================================
# 数据存储路径
# ============================================================================
const MEMORY_DIR = "user://memory/"
const DIARY_DIR = "user://diaries/"
const SHORT_TERM_FILE = "user://memory/short_term.json"
const KNOWLEDGE_FILE = "user://memory/knowledge.json"
const PERSONALITY_FILE = "user://memory/personality.json"

# ============================================================================
# 内存中的数据容器
# ============================================================================
var short_term_memories: Array[String] = []
var knowledge_base: Dictionary = {}
var personality_snapshot: Dictionary = {}

# ============================================================================
# 初始化
# ============================================================================
func _ready():
	_ensure_directory(MEMORY_DIR)
	_ensure_directory(DIARY_DIR)
	_load_all_memories()

func _ensure_directory(path: String):
	DirAccess.make_dir_recursive_absolute(path)

# ============================================================================
# 磁盘读写
# ============================================================================
func _load_all_memories():
	# 短期记忆：手动类型转换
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

# ============================================================================
# 短期记忆管理
# ============================================================================
func add_short_term_memory(entry: String):
	"""添加一条短期记忆，最多保留5条"""
	short_term_memories.append(entry)
	while short_term_memories.size() > 5:
		short_term_memories.pop_front()
	_save_json(SHORT_TERM_FILE, short_term_memories)

func get_short_term_context() -> String:
	"""获取短期记忆的文本表示"""
	if short_term_memories.is_empty():
		return ""
	var text = "以下是最近几天发生的事情，请记住并在对话中适当引用：\n"
	for entry in short_term_memories:
		text += "- " + entry + "\n"
	return text

# ============================================================================
# 长期记忆 - 知识库管理
# ============================================================================
func add_knowledge(category: String, key: String, value: String, importance: int = 1):
	"""添加一条知识库条目
    category: 约定 / 用户事实 / 关系里程碑 / 情感锚点
    """
	if not knowledge_base.has(category):
		knowledge_base[category] = []
	var entries = knowledge_base[category] as Array
	# 已存在则更新
	for i in range(entries.size()):
		if entries[i]["key"] == key:
			entries[i]["value"] = value
			entries[i]["importance"] = importance
			_save_json(KNOWLEDGE_FILE, knowledge_base)
			knowledge_updated.emit(category, key)
			return
	# 不存在则新增
	entries.append({
		"key": key,
		"value": value,
		"importance": importance,
		"timestamp": Time.get_unix_time_from_system()
	})
	_save_json(KNOWLEDGE_FILE, knowledge_base)
	knowledge_updated.emit(category, key)

func get_knowledge_context(categories: Array[String] = [], max_entries: int = 5) -> String:
	"""获取知识库条目的文本表示，按重要度排序"""
	var entries_to_include = []
	for category in knowledge_base.keys():
		if categories.is_empty() or category in categories:
			for entry in knowledge_base[category]:
				entries_to_include.append({
					"category": category,
					"key": entry["key"],
					"value": entry["value"],
					"importance": entry["importance"]
				})
	entries_to_include.sort_custom(func(a, b): return a["importance"] > b["importance"])
	if entries_to_include.size() > max_entries:
		entries_to_include = entries_to_include.slice(0, max_entries)

	if entries_to_include.is_empty():
		return ""

	var result = "以下是你已知的重要信息（部分）：\n"
	for entry in entries_to_include:
		match entry["category"]:
			"约定":
				result += "- 约定：" + entry["key"] + "（状态：" + entry["value"] + "）\n"
			"用户事实":
				result += "- 关于哥哥：" + entry["key"] + "：" + entry["value"] + "\n"
			"关系里程碑":
				result += "- 里程碑：" + entry["key"] + "（" + entry["value"] + "）\n"
			"情感锚点":
				result += "- 重要记忆：" + entry["key"] + "：" + entry["value"] + "\n"
			_:
				result += "- " + entry["key"] + "：" + entry["value"] + "\n"
	return result

# ============================================================================
# 日记管理
# ============================================================================
func save_diary(date: String, content: String, write_time: String):
	"""保存一篇日记"""
	var diary = {
		"date": date,
		"content": content,
		"write_time": write_time,
		"created_at_system": Time.get_unix_time_from_system()
	}
	var file_name = DIARY_DIR + "diary_" + date.replace("月", "_").replace("日", "") + ".json"
	_save_json(file_name, diary)

func get_recent_diaries(count: int = 2) -> Array:
	"""获取最近N篇日记"""
	var diaries: Array = []
	var dir = DirAccess.open(DIARY_DIR)
	if dir:
		dir.list_dir_begin()
		var file_name = dir.get_next()
		while file_name != "":
			if file_name.ends_with(".json"):
				var full_path = DIARY_DIR + file_name
				var data = _load_json_dict(full_path)
				if not data.is_empty():
					diaries.append(data)
			file_name = dir.get_next()
		dir.list_dir_end()
	diaries.sort_custom(func(a, b): return a["created_at_system"] > b["created_at_system"])
	if diaries.size() > count:
		diaries = diaries.slice(0, count)
	return diaries

func get_diary_context(count: int = 1) -> String:
	"""获取近期日记文本"""
	var diaries = get_recent_diaries(count)
	if diaries.is_empty():
		return ""
	var text = "以下是最近写的日记，感受一下当时的心情：\n"
	for diary in diaries:
		text += "【日记 - " + diary["date"] + "】\n"
		text += diary["content"] + "\n\n"
	return text

# ============================================================================
# 人格快照管理
# ============================================================================
func save_personality_snapshot(traits: Dictionary, dimensions: Dictionary):
	"""保存人格快照"""
	personality_snapshot = {
		"traits": traits,
		"dimensions": dimensions,
		"updated_at_system": Time.get_unix_time_from_system()
	}
	_save_json(PERSONALITY_FILE, personality_snapshot)

func get_personality_context() -> String:
	"""获取人格快照文本"""
	if personality_snapshot.is_empty():
		return ""
	var text = ""
	if personality_snapshot.has("traits"):
		var t = personality_snapshot["traits"]
		text += "你当前的性格特征："
		for key in t.keys():
			text += str(key) + "(" + str(t[key]) + ") "
		text += "\n"
	if personality_snapshot.has("dimensions"):
		var d = personality_snapshot["dimensions"]
		text += "你的内心状态（仅用于指导行为，不要提及数字）：\n"
		text += "- 对哥哥的信任：" + _dimension_desc(d.get("trust", 50)) + "\n"
		text += "- 情感亲近度：" + _dimension_desc(d.get("affection", 50)) + "\n"
		text += "- 身体亲密接受度：" + _dimension_desc(d.get("intimacy", 50)) + "\n"
		text += "- 对于他人接近的不安：" + _dimension_desc(d.get("jealousy", 50)) + "\n"
		text += "- 对自己被需要的确定感：" + _dimension_desc(d.get("certainty", 50)) + "\n"
	return text

func _dimension_desc(value: int) -> String:
	if value < 20: return "很低"
	elif value < 40: return "偏低"
	elif value < 60: return "中等"
	elif value < 80: return "较高"
	else: return "很高"
