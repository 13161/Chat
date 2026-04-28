# scripts/ai_manager.gd
extends Node

# 对话上下文
var conversation_context: ConversationContext = ConversationContext.new()

# 未完成的叙事钩子（数组存多个钩子的字典）
var narrative_hooks: Array[Dictionary] = []

# HTTP请求节点（主聊天）
@onready var http_request: HTTPRequest = get_node("HTTPRequest")
# 总结专用HTTP请求节点
@onready var summary_http: HTTPRequest = get_node("SummaryHTTP")

signal ai_response_received(response_text: String)
# 当总结完成且对话历史被清理后，可能需要更新UI（可选）
signal context_trimmed()

# Token限制常量
const MAX_CONTEXT_TOKENS = 25000   # 70%阈值，开始触发异步总结
const HARD_LIMIT_TOKENS = 40000   # 85%阈值，强制同步总结
const TOKEN_RATIO = 1.8           # 粗略估算：1字符≈1.8token

func _ready():
	http_request.request_completed.connect(_on_request_completed)
	summary_http.request_completed.connect(_on_summary_completed)

# 估算文本token数（简单字符计数）
func _estimate_tokens(text: String) -> int:
	return ceili(text.length() * TOKEN_RATIO)

# 计算当前上下文总token（系统提示 + 对话历史 + 钩子）
func _context_total_tokens() -> int:
	var total = _estimate_tokens(_build_enriched_prompt())
	for msg in conversation_context.messages:
		total += _estimate_tokens(str(msg))
	return total

# 构造包含记忆和钩子的系统提示
func _build_enriched_prompt() -> String:
	var memory = ""
	memory += MemoryManager.get_personality_context()
	memory += MemoryManager.get_short_term_context()
	memory += MemoryManager.get_knowledge_context([], 5)
	memory += MemoryManager.get_diary_context(1)

	# 添加叙事钩子
	if not narrative_hooks.is_empty():
		memory += "\n[未完成的对话]\n"
		for hook in narrative_hooks:
			memory += "- " + hook["hook"] + "\n"
			if hook.has("pending_question") and hook["pending_question"] != "":
				memory += "  你可以找个合适的机会问哥哥：" + hook["pending_question"] + "\n"

	if memory.strip_edges() != "":
		return GlobalConfig.SYSTEM_PROMPT + "\n\n[你的记忆与状态]\n" + memory
	return GlobalConfig.SYSTEM_PROMPT

# 发送消息主函数（包含Token检查）
func send_message(user_message: String):

	# 先估算加入本消息后的总Token
	var temp_ctx = conversation_context.get_context_array()
	temp_ctx.append({"role": "user", "content": user_message})
	var estimated = _context_total_tokens() + _estimate_tokens(_build_enriched_prompt())
	print("当前上下文预估 token: ", estimated, " / 硬限制: ", HARD_LIMIT_TOKENS)
	# 检查阈值
	if estimated >= HARD_LIMIT_TOKENS:
		print("Token预算超过硬限制，执行强制总结...")
		# 强制总结，需要同步等待
		await _force_summarize()
		# 重新计算是否还需要再次总结（极端情况）
		estimated = _context_total_tokens() + _estimate_tokens(_build_enriched_prompt())
		# 如果仍然很高，可以直接截断最早的消息
		while estimated >= HARD_LIMIT_TOKENS and conversation_context.messages.size() > 4:
			conversation_context.messages.pop_front()
			estimated = _context_total_tokens() + _estimate_tokens(_build_enriched_prompt())

	elif estimated >= MAX_CONTEXT_TOKENS:
		print("Token预算超过安全阈值，触发后台总结...")
		# 异步总结，不阻塞当前发送
		_request_summary(false)

	# 正常发送
	conversation_context.add_message("user", user_message)
	var messages = [{"role": "system", "content": _build_enriched_prompt()}]
	messages.append_array(conversation_context.get_context_array())

	var body = JSON.stringify({
		"model": GlobalConfig.MODEL_NAME,
		"messages": messages,
		"temperature": 0.9,
		"max_tokens": 512
	})
	var headers = [
		"Content-Type: application/json",
		"Authorization: Bearer " + GlobalConfig.API_KEY
	]
	http_request.request(GlobalConfig.API_URL, headers, HTTPClient.METHOD_POST, body)

# 正常回复处理
func _on_request_completed(_result, _response_code, _headers, body):
	if _result != HTTPRequest.RESULT_SUCCESS:
		print("HTTP请求未成功: ", _result)
		return
	if _response_code != 200:
		print("API返回错误码: ", _response_code)
		return

	var json = JSON.new()
	if json.parse(body.get_string_from_utf8()) == OK:
		var response_text = json.data["choices"][0]["message"]["content"]
		ai_response_received.emit(response_text)
		conversation_context.add_message("assistant", response_text)

# ===================== 总结相关 =====================

# 请求总结（is_forced: 是否强制同步）
func _request_summary(is_forced: bool):
	# 使用独立的summary_http，不干扰主聊天
	if summary_http.get_http_client_status() != HTTPClient.STATUS_DISCONNECTED:
		print("已有总结请求在进行中，跳过")
		return

	# 准备对话历史文本（只取当前未总结的部分）
	var messages = conversation_context.get_context_array()
	var conversation_text = ""
	for msg in messages:
		var prefix = "哥哥: " if msg["role"] == "user" else "Yuki: "
		conversation_text += prefix + msg["content"] + "\n"

	var summary_prompt = """你是一个记忆助手，正在阅读一段聊天记录。请按以下JSON格式输出总结（不要包含其他内容）：
{
  "completed_events": [
    {
      "summary": "用一两句话概括这个已完成的事件",
      "facts": [
        {"category": "约定/用户事实/关系里程碑", "key": "事实简述", "value": "具体内容", "importance": 1}
      ],
      "emotional_highlight": "如果事件中有特别的情感瞬间，写一句Yuki的内心独白，否则留空字符串"
    }
  ],
  "unfinished_events": [
    {
      "hook": "用Yuki的语气，简短描述这个未完成的话题",
      "last_emotion": "犹豫/期待/担心等",
      "pending_question": "Yuki可以向哥哥提出的关于这个话题的问题"
    }
  ]
}
聊天记录：
""" + conversation_text

	var body = JSON.stringify({
		"model": GlobalConfig.MODEL_NAME,
		"messages": [{"role": "system", "content": summary_prompt}],
		"temperature": 0.4,
		"max_tokens": 1024,
		"response_format": {"type": "json_object"}
	})
	var headers = [
		"Content-Type: application/json",
		"Authorization: Bearer " + GlobalConfig.API_KEY
	]
	summary_http.request(GlobalConfig.API_URL, headers, HTTPClient.METHOD_POST, body)

# 总结回调
func _on_summary_completed(_result, _response_code, _headers, body):
	if _result != HTTPRequest.RESULT_SUCCESS or _response_code != 200:
		print("总结请求失败")
		return

	# ★ 新增：打印原始响应内容
	var raw_text = body.get_string_from_utf8()
	print("========== 总结原始响应 ==========")
	print(raw_text)
	print("==================================")

	var json = JSON.new()
	if json.parse(raw_text) != OK:
		print("总结JSON解析失败")
		return

	var data = json.data

	# ★ 新增：打印结构化总结内容
	if data.has("completed_events"):
		print("---------- 已完成事件 ----------")
		for event in data["completed_events"]:
			if event.has("summary") and event["summary"] != "":
				print("摘要: ", event["summary"])
			if event.has("facts") and not event["facts"].is_empty():
				for fact in event["facts"]:
					print("  - 事实[", fact.get("category", ""), "]: ", fact.get("key", ""), " -> ", fact.get("value", ""))
			if event.has("emotional_highlight") and event["emotional_highlight"] != "":
				print("  - 情感高亮: ", event["emotional_highlight"])
		print("-------------------------------")

	if data.has("unfinished_events"):
		print("---------- 未完成事件钩子 ----------")
		for ue in data["unfinished_events"]:
			if ue.has("hook") and ue["hook"] != "":
				print("钩子: ", ue["hook"])
			if ue.has("pending_question") and ue["pending_question"] != "":
				print("问题: ", ue["pending_question"])
		print("----------------------------------")

	# 处理已完成事件（原代码保持不变）
	if data.has("completed_events"):
		for event in data["completed_events"]:
			if event.has("summary") and event["summary"] != "":
				MemoryManager.add_short_term_memory(event["summary"])
			if event.has("facts"):
				for fact in event["facts"]:
					MemoryManager.add_knowledge(fact["category"], fact["key"], fact["value"], fact.get("importance", 1))
		_trim_conversation()

	# 处理叙事钩子（原代码保持不变）
	narrative_hooks.clear()
	if data.has("unfinished_events"):
		for ue in data["unfinished_events"]:
			narrative_hooks.append(ue)

# 强制同步总结（等待总结完成）
func _force_summarize():
	_request_summary(true)
	# 等待总结完成信号（简化处理：我们用一个小延迟，实际可改进为信号等待）
	await get_tree().create_timer(2.0).timeout
	# 通常总结会异步返回，这里我们采用保守截断：直接移除最早一半的消息
	var to_remove = conversation_context.messages.size() / 2
	for i in range(to_remove):
		if not conversation_context.messages.is_empty():
			conversation_context.messages.pop_front()
	# 同时添加一条简短的钩子
	if narrative_hooks.is_empty():
		narrative_hooks.append({"hook": "我们刚才聊到一半，突然中断了...", "pending_question": "哥哥你之前想说什么来着？"})

# 清理对话历史（保留最近3轮）
func _trim_conversation():
	var keep = 3 * 2  # 3轮对话 = 6条消息
	while conversation_context.messages.size() > keep:
		conversation_context.messages.pop_front()
	context_trimmed.emit()
