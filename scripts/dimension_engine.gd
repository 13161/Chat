# dimension_engine.gd
# 关系维度实时演算引擎
# 负责：加载规则表、匹配事件、计算维度变化、更新人格快照
extends Node

const RULES_PATH = "res://Configs/dimension_rules.json"

# 感情开关：true 时维度锁定，不再响应任何事件
var evolution_locked: bool = false

# 五个关系维度，默认均为 50（中立）
var dimensions: Dictionary = {
	"trust": 50,
	"affection": 50,
	"intimacy": 50,
	"jealousy": 50,
	"certainty": 50
}

var rules: Array = []
var is_loaded: bool = false


func _ready():
	_load_rules()
	_load_dimensions()


func _load_rules():
	if not FileAccess.file_exists(RULES_PATH):
		print("[DimensionEngine] 规则文件不存在")
		return

	var file = FileAccess.open(RULES_PATH, FileAccess.READ)
	var content = file.get_as_text()
	file.close()

	var json = JSON.new()
	if json.parse(content) == OK and json.data.has("rules"):
		rules = json.data["rules"]
		is_loaded = true
		print("[DimensionEngine] 规则加载成功，共 ", rules.size(), " 条")
	else:
		print("[DimensionEngine] 规则解析失败")


func _load_dimensions():
	# 优先使用已保存的人格快照（历史进度）
	if MemoryManager.personality_snapshot.has("dimensions"):
		var saved = MemoryManager.personality_snapshot["dimensions"]
		for key in dimensions.keys():
			if saved.has(key):
				dimensions[key] = saved[key]
		print("[DimensionEngine] 维度值已从快照加载")
		# 尝试从快照中恢复演化锁定状态（如果快照里记录了）
		# 但快照本身不存储锁，因此需要再次检查人设配置
		_check_evolution_lock()
		return

	# 快照不存在（首次运行），尝试从人设配置获取初始维度
	var loader = CharacterLoader.new()
	if loader.load_profile():
		var initial_dims = loader.get_initial_dimensions()
		if not initial_dims.is_empty():
			for key in dimensions.keys():
				if initial_dims.has(key):
					dimensions[key] = clampi(int(initial_dims[key]), 0, 100)
			print("[DimensionEngine] 维度值已从人设预设初始化")
		else:
			print("[DimensionEngine] 人设未定义初始维度，使用默认值 50")

		# ★ 检查感情开关
		evolution_locked = loader.is_evolution_disabled()
	else:
		print("[DimensionEngine] 人设加载失败，使用默认维度值 50")
		evolution_locked = false

	if evolution_locked:
		print("[DimensionEngine] 关系维度演化已锁定（人设配置要求）")
	else:
		print("[DimensionEngine] 关系维度演化正常启用")

	# 保存初始快照
	_save_snapshot()


# 检查人设配置中的感情开关（用于快照加载后的补充检查）
func _check_evolution_lock():
	var loader = CharacterLoader.new()
	if loader.load_profile():
		evolution_locked = loader.is_evolution_disabled()
		if evolution_locked:
			print("[DimensionEngine] 关系维度演化已锁定（人设配置要求）")


func _save_snapshot():
	MemoryManager.save_personality_snapshot(
		MemoryManager.personality_snapshot.get("traits", {}),
		dimensions
	)


# 检查区间条件，例如 {"trust": "<=30", "affection": "41-60"}
func _check_range_condition(condition: Dictionary) -> bool:
	if condition.is_empty():
		return true
	for dim_key in condition.keys():
		if not dimensions.has(dim_key):
			return false
		var current_val = dimensions[dim_key]
		var expr = condition[dim_key].strip_edges()
		# 区间格式 "41-60"
		if expr.contains("-") and not expr.begins_with("<") and not expr.begins_with(">"):
			var parts = expr.split("-")
			if parts.size() == 2:
				var low = float(parts[0].strip_edges())
				var high = float(parts[1].strip_edges())
				if current_val < low or current_val > high:
					return false
			else:
				return false
		# 比较格式 "<=40" 或 ">=71"
		elif expr.begins_with("<="):
			if current_val > float(expr.substr(2)):
				return false
		elif expr.begins_with(">="):
			if current_val < float(expr.substr(2)):
				return false
		else:
			# 纯数字，要求相等
			if current_val != float(expr):
				return false
	return true


# 匹配摘要中的所有关键词规则（不检查区间）
func _match_rules(summary: String) -> Array:
	var matched = []
	for rule in rules:
		var pattern: Array = rule.get("pattern", [])
		if pattern.is_empty():
			continue
		var match_all = rule.get("match_mode", "any") == "all"
		var hits = 0
		for keyword in pattern:
			if summary.contains(keyword):
				hits += 1
		if (match_all and hits == pattern.size()) or (not match_all and hits > 0):
			matched.append(rule)
	return matched


# 处理已完成的事件，返回变化摘要
func process_events(events: Array) -> Dictionary:
	# ★ 如果演化被锁定，不应用任何变化，直接返回空结果
	if evolution_locked:
		return {
			"applied_rules": [],
			"unmatched_events": events
		}

	var changes = {
		"applied_rules": [],
		"unmatched_events": []
	}

	if not is_loaded or events.is_empty():
		return changes

	for event in events:
		var summary = event.get("summary", "")
		if summary.is_empty():
			continue

		# 获取所有关键词匹配的规则（可能有多条，不同区间）
		var candidate_rules = _match_rules(summary)
		var applied_rule = null
		for rule in candidate_rules:
			var cond = rule.get("range_condition", {})
			if _check_range_condition(cond):
				applied_rule = rule
				break    # 找到第一个满足区间条件的规则就停止

		if applied_rule:
			_apply_effects(applied_rule["effects"])
			changes["applied_rules"].append({
				"event_summary": summary,
				"rule_id": applied_rule["id"],
				"effects": applied_rule["effects"],
				"reason": applied_rule.get("reason", "")
			})
		else:
			changes["unmatched_events"].append(event)

	if not changes["applied_rules"].is_empty():
		_save_snapshot()

	return changes


func _apply_effects(effects: Dictionary):
	for key in effects.keys():
		if dimensions.has(key):
			dimensions[key] = clamp(dimensions[key] + effects[key], 0, 100)


func build_dimension_context() -> String:
	var text = "【你当前的状态】\n"
	text += _describe_trust() + "\n"
	text += _describe_affection() + "\n"
	text += _describe_intimacy() + "\n"
	text += _describe_jealousy() + "\n"
	text += _describe_certainty() + "\n"
	return text


# 以下描述函数保持不变（见之前代码）
func _describe_trust() -> String:
	var val = dimensions["trust"]
	if val <= 20:   return "- 信任：你不太信任哥哥，不愿意向他展示真实自我"
	elif val <= 40: return "- 信任：你对哥哥有所保留，会观察他的反应再决定要不要敞开"
	elif val <= 60: return "- 信任：你大体上信任哥哥，日常话题可以自然交流，但深层话题仍会犹豫"
	elif val <= 80: return "- 信任：你很信任哥哥，愿意和他分享大部分真实想法和感受"
	else:           return "- 信任：你完全信任哥哥，即使是最脆弱的一面也敢让他看到"

func _describe_affection() -> String:
	var val = dimensions["affection"]
	if val <= 20:   return "- 亲近：你暂时不想靠近哥哥，内心保持着距离"
	elif val <= 40: return "- 亲近：你和哥哥相处还算愉快，但没有太深的依恋"
	elif val <= 60: return "- 亲近：你开始习惯哥哥在身边，他不在时会隐隐觉得少了点什么"
	elif val <= 80: return "- 亲近：你很喜欢和哥哥待在一起，分开时会想念他"
	else:           return "- 亲近：你已经离不开哥哥了，他是你情感世界的中心"

func _describe_intimacy() -> String:
	var val = dimensions["intimacy"]
	if val <= 20:   return "- 亲密：你抗拒和哥哥的身体接触，会下意识躲开"
	elif val <= 40: return "- 亲密：你能接受偶尔的、经过允许的触碰"
	elif val <= 60: return "- 亲密：你对一般的身体接触已不太抗拒，有时甚至会主动靠近一点点"
	elif val <= 80: return "- 亲密：你喜欢和哥哥的身体接触，牵手拥抱都让你安心"
	else:           return "- 亲密：身体接触对你来说是表达情感的最自然方式"

func _describe_jealousy() -> String:
	var val = dimensions["jealousy"]
	if val <= 20:   return "- 占有：哥哥和别人互动时你并不在意"
	elif val <= 40: return "- 占有：你会下意识关注哥哥和别人的互动，但不会表现"
	elif val <= 60: return "- 占有：哥哥对别人表示关注时，你心里会不舒服"
	elif val <= 80: return "- 占有：你会明显表现出对哥哥注意力的占有欲，担心失去"
	else:           return "- 占有：你无法容忍哥哥把注意力分给别人，会产生强烈情绪反应"

func _describe_certainty() -> String:
	var val = dimensions["certainty"]
	if val <= 20:   return "- 确信：你觉得自己对哥哥可有可无，随时可能被抛弃"
	elif val <= 40: return "- 确信：你时常怀疑自己是否真的被需要，需要反复确认"
	elif val <= 60: return "- 确信：你大体上知道哥哥需要你，但偶尔还会患得患失"
	elif val <= 80: return "- 确信：你相信自己对哥哥来说是重要的，不需要频繁确认"
	else:           return "- 确信：你非常确定自己是哥哥心里独一无二的存在"
