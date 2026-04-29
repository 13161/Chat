# character_loader.gd
# v2.0 - 扁平化自由人设，无预设维度
class_name CharacterLoader
extends RefCounted

const PROFILE_PATH = "res://Configs/character_profile.json"

var profile_data: Dictionary = {}
var is_loaded: bool = false
var load_error: String = ""


func load_profile() -> bool:
	if not FileAccess.file_exists(PROFILE_PATH):
		load_error = "人设配置文件不存在: " + PROFILE_PATH
		is_loaded = false
		return false

	var file = FileAccess.open(PROFILE_PATH, FileAccess.READ)
	var content = file.get_as_text()
	file.close()

	var json = JSON.new()
	var err = json.parse(content)
	if err != OK:
		load_error = "人设JSON解析失败: " + json.get_error_message()
		is_loaded = false
		return false

	profile_data = json.data

	if not _validate_profile():
		is_loaded = false
		return false

	is_loaded = true
	return true


func _validate_profile() -> bool:
	if not profile_data.has("format_version"):
		load_error = "缺少 format_version 字段"
		return false

	if profile_data.get("format_version") != "2.0":
		load_error = "不支持的 format_version: " + str(profile_data.get("format_version"))
		return false

	if profile_data.has("traits") and not (profile_data["traits"] is Dictionary):
		load_error = "traits 必须是对象格式"
		return false

	# 全部通过
	return true


func build_core_prompt() -> String:
	if not is_loaded:
		return "你是Yuki。"

	var prompt = "你是Yuki。"

	# meta 描述
	if profile_data.has("meta") and profile_data["meta"] is Dictionary:
		var meta = profile_data["meta"]
		if meta.has("description") and not meta["description"].is_empty():
			prompt += "\n\n" + meta["description"]

	# traits - 全部平铺
	if profile_data.has("traits") and not profile_data["traits"].is_empty():
		var traits = profile_data["traits"]
		prompt += "\n\n【你的设定】"
		for key in traits.keys():
			var value = traits[key]
			if value is String and not value.is_empty():
				prompt += "\n- " + key + "：" + value
			elif value is Array and not value.is_empty():
				prompt += "\n- " + key + "：" + ", ".join(value)

	# 互动要求
	prompt += "\n\n【互动要求】\n"
	prompt += "- 以对话而非叙述回应，避免括号描述动作\n"
	prompt += "- 每次回复简短，保持日常口语\n"
	prompt += "- 称谓和语气严格遵循设定\n"

	return prompt


func get_bubble_color() -> Color:
	if is_loaded and profile_data.has("visual"):
		var visual = profile_data["visual"]
		if visual is Dictionary and visual.has("气泡颜色") and not visual["气泡颜色"].is_empty():
			return Color(visual["气泡颜色"])
	return Color(1.0, 0.88, 0.90)

# 新增函数：获取初始维度字典，若未定义则返回空字典
func get_initial_dimensions() -> Dictionary:
	if is_loaded and profile_data.has("initial_dimensions"):
		var init = profile_data["initial_dimensions"]
		if init is Dictionary:
			return init
	return {}

# 检查人设是否禁用了关系维度演化
func is_evolution_disabled() -> bool:
	if is_loaded and profile_data.has("initial_dimensions"):
		var init = profile_data["initial_dimensions"]
		if init is Dictionary:
			return init.get("_disable_evolution", false)
	return false

# 获取立绘路径
func get_portrait_path() -> String:
	if is_loaded and profile_data.has("visual"):
		var visual = profile_data["visual"]
		if visual is Dictionary and visual.has("portrait") and not visual["portrait"].is_empty():
			var path = visual["portrait"]
			if FileAccess.file_exists(path):
				return path
	return ""  # 空字符串表示使用默认立绘

# 获取背景图路径
func get_background_path() -> String:
	if is_loaded and profile_data.has("visual"):
		var visual = profile_data["visual"]
		if visual is Dictionary and visual.has("background_image") and not visual["background_image"].is_empty():
			var path = visual["background_image"]
			if FileAccess.file_exists(path):
				return path
	return ""  # 空字符串表示使用纯色背景

# 获取故事时间配置
func get_story_time_config() -> Dictionary:
	if is_loaded and profile_data.has("story_time_config"):
		var cfg = profile_data["story_time_config"]
		if cfg is Dictionary:
			return cfg
	return {}
