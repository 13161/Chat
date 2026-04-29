# story_time_manager.gd
extends Node

const SAVE_PATH = "user://memory/story_time.json"

# 当前时间数据
var era_year: int = 1
var month: int = 3
var day: int = 3
var time_of_day: String = "下午"
var total_days: int = 1
var current_xun: int = 1
var xun_day: int = 1

# 配置（从人设中读取）
var era_name: String = "与Yuki相识的第"
var year_suffix: String = "年"
var xun_day_names: Array = ["旬一", "旬二", "旬中", "旬四", "旬末"]
var rest_days: Array = [5]

var _initialized: bool = false

func _ready():
	_load_or_init_time()


func _load_or_init_time():
	if FileAccess.file_exists(SAVE_PATH):
		_load_time()
	else:
		_init_from_character_config()
	_save_time()
	_initialized = true


func _load_time():
	var file = FileAccess.open(SAVE_PATH, FileAccess.READ)
	var content = file.get_as_text()
	file.close()
	var json = JSON.new()
	if json.parse(content) == OK and json.data is Dictionary:
		var data = json.data
		era_year = int(data.get("era_year", 1))
		month = int(data.get("month", 3))
		day = int(data.get("day", 3))
		time_of_day = str(data.get("time_of_day", "下午"))
		total_days = int(data.get("total_days", 1))
		current_xun = int(data.get("current_xun", 1))
		xun_day = int(data.get("xun_day", 1))
		era_name = str(data.get("era_name", era_name))
		year_suffix = str(data.get("year_suffix", year_suffix))
		# 数组处理：确保是 Array 并复制
		xun_day_names.clear()
		if data.has("xun_day_names"):
			var arr = data["xun_day_names"]
			if arr is Array:
				for item in arr:
					xun_day_names.append(str(item))
		rest_days.clear()
		if data.has("rest_days"):
			var arr = data["rest_days"]
			if arr is Array:
				for item in arr:
					rest_days.append(int(item))
		print("[StoryTime] 时间已从存档加载：", get_formatted_date())
	else:
		_init_from_character_config()


func _init_from_character_config():
	var loader = CharacterLoader.new()
	if loader.load_profile():
		var cfg = loader.get_story_time_config()
		if not cfg.is_empty():
			month = int(cfg.get("start_month", 3))
			day = int(cfg.get("start_day", 3))
			time_of_day = str(cfg.get("start_time_of_day", "下午"))
			era_name = str(cfg.get("era_name", era_name))
			year_suffix = str(cfg.get("year_suffix", year_suffix))
			if cfg.has("xun_days"):
				var arr = cfg["xun_days"]
				if arr is Array and arr.size() == 5:
					xun_day_names.clear()
					for name in arr:
						xun_day_names.append(str(name))
			if cfg.has("rest_days"):
				rest_days.clear()
				for d in cfg["rest_days"]:
					rest_days.append(int(d))
			total_days = 1
	else:
		pass

	_calculate_xun()
	print("[StoryTime] 时间已从人设配置初始化：", get_formatted_date())


func _calculate_xun():
	var d = day - 1
	current_xun = d / 5 + 1
	xun_day = d % 5 + 1


func _save_time():
	var data = {
		"era_year": era_year,
		"month": month,
		"day": day,
		"time_of_day": time_of_day,
		"total_days": total_days,
		"current_xun": current_xun,
		"xun_day": xun_day,
		"era_name": era_name,
		"year_suffix": year_suffix,
		"xun_day_names": xun_day_names,
		"rest_days": rest_days
	}
	var file = FileAccess.open(SAVE_PATH, FileAccess.WRITE)
	file.store_string(JSON.stringify(data))
	file.close()


func advance_time(time_elapsed: String):
	time_elapsed = time_elapsed.strip_edges().to_lower()
	var delta_days: int = 0
	var delta_periods: int = 0

	if time_elapsed.contains("分钟") or time_elapsed.contains("不到一小时"):
		delta_days = 0
	elif time_elapsed.contains("小时"):
		delta_days = 0
		delta_periods = 1
	elif time_elapsed == "一天" or time_elapsed.contains("一天"):
		delta_days = 1
	elif time_elapsed.contains("两天"):
		delta_days = 2
	elif time_elapsed.contains("三天"):
		delta_days = 3
	elif time_elapsed.contains("四天"):
		delta_days = 4
	elif time_elapsed.contains("五天"):
		delta_days = 5
	elif time_elapsed.contains("六天"):
		delta_days = 6
	elif time_elapsed.contains("一周") or time_elapsed.contains("七天"):
		delta_days = 7
	elif time_elapsed.contains("两周"):
		delta_days = 14
	elif time_elapsed.contains("一个月"):
		delta_days = 30
	elif time_elapsed.contains("几个月") or time_elapsed.contains("半年"):
		delta_days = 180
	elif time_elapsed.contains("一年"):
		delta_days = 360
	elif time_elapsed.contains("几年") or time_elapsed.contains("很久"):
		delta_days = 360 * 3
	else:
		delta_days = 0

	if delta_days == 0 and delta_periods == 0:
		return

	if delta_days == 0:
		_advance_time_of_day(delta_periods)
	else:
		_add_days(delta_days)

	_calculate_xun()
	_save_time()
	print("[StoryTime] 时间推进至：", get_formatted_date())


func _advance_time_of_day(count: int):
	var periods = ["上午", "下午", "傍晚", "夜晚"]
	var idx = periods.find(time_of_day)
	if idx == -1: idx = 0
	for i in range(count):
		idx = (idx + 1) % periods.size()
	time_of_day = periods[idx]


func _add_days(days: int):
	total_days += days
	for i in range(days):
		day += 1
		if day > 30:
			day = 1
			month += 1
			if month > 12:
				month = 1
				era_year += 1
	time_of_day = "上午"


func get_formatted_date() -> String:
	var xun_name = ""
	if xun_day >= 1 and xun_day <= xun_day_names.size():
		xun_name = str(xun_day_names[xun_day - 1])
	return era_name + str(era_year) + year_suffix + " " + str(month) + "月" + str(day) + "日 " + time_of_day + " " + xun_name

func get_short_date() -> String:
	return "第" + str(era_year) + "年 " + str(month) + "月" + str(day) + "日 " + time_of_day

func get_total_days_str() -> String:
	return "相识的第" + str(total_days) + "天"

func is_rest_day() -> bool:
	# rest_days 是弱类型数组，手动检查
	for d in rest_days:
		if int(d) == xun_day:
			return true
	return false
