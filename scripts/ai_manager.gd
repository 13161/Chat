# ai_manager.gd
extends Node

var conversation_context: ConversationContext = ConversationContext.new()
var narrative_hooks: Array[Dictionary] = []

@onready var http_request: HTTPRequest = get_node("HTTPRequest")
@onready var summary_http: HTTPRequest = get_node("SummaryHTTP")

signal ai_response_received(response_text: String)
signal context_trimmed()

const MAX_CONTEXT_TOKENS =	25000
const HARD_LIMIT_TOKENS =	40000
const TOKEN_RATIO = 1.8
const CONTEXT_BACKUP_FILE = "user://session_backup.json"

# 故事书文件路径
const CHAPTERS_FILE = "user://story/chapters.json"
const INTERLUDES_FILE = "user://story/interludes.json"
const VERSES_FILE = "user://story/verses.json"


func _ready():
	http_request.request_completed.connect(_on_request_completed)
	summary_http.request_completed.connect(_on_summary_completed)
	_ensure_story_directories()


func _ensure_story_directories():
	DirAccess.make_dir_recursive_absolute("user://story")


func _estimate_tokens(text: String) -> int:
	return ceili(text.length() * TOKEN_RATIO)


func _context_total_tokens() -> int:
	var total = _estimate_tokens(_build_enriched_prompt())
	for msg in conversation_context.messages:
		total += _estimate_tokens(str(msg))
	return total


func _build_enriched_prompt() -> String:
	var memory = ""
	memory += DimensionEngine.build_dimension_context() + "\n"
	memory += _build_time_context() + "\n"
	memory += MemoryManager.get_short_term_context()
	memory += MemoryManager.get_knowledge_context([], 5)
	memory += MemoryManager.get_diary_context(1)

	var ongoing_hooks = MemoryManager.get_ongoing_hooks()
	if not narrative_hooks.is_empty() or not ongoing_hooks.is_empty():
		memory += "\n[未完成的对话]\n"
		for hook in narrative_hooks:
			memory += "- " + hook["hook"] + "\n"
		for hook_text in ongoing_hooks:
			memory += "- " + hook_text + "\n"

	var core = GlobalConfig.CORE_SYSTEM_PROMPT
	if memory.strip_edges() != "":
		var formatted_memory = "[你的记忆与状态]\n" + memory
		return core.replace(GlobalConfig.MEMORY_LABEL, formatted_memory)
	else:
		return core.replace(GlobalConfig.MEMORY_LABEL, "")


func send_message(user_message: String):
	var temp_ctx = conversation_context.get_context_array()
	temp_ctx.append({"role": "user", "content": user_message})
	var estimated = _context_total_tokens() + _estimate_tokens(_build_enriched_prompt())
	print("当前上下文预估 token: ", estimated, " / 硬限制: ", HARD_LIMIT_TOKENS)

	if estimated >= HARD_LIMIT_TOKENS:
		print("Token超过硬限制，执行强制总结...")
		await _force_summarize()
		while estimated >= HARD_LIMIT_TOKENS and conversation_context.messages.size() > 4:
			conversation_context.messages.pop_front()
			estimated = _context_total_tokens() + _estimate_tokens(_build_enriched_prompt())
	elif estimated >= MAX_CONTEXT_TOKENS:
		print("Token超过安全阈值，触发后台总结...")
		_request_summary(false)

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


func _on_request_completed(_result, _response_code, _headers, body):
	if _result != HTTPRequest.RESULT_SUCCESS or _response_code != 200:
		return
	var json = JSON.new()
	if json.parse(body.get_string_from_utf8()) == OK:
		var response_text = json.data["choices"][0]["message"]["content"]
		ai_response_received.emit(response_text)
		conversation_context.add_message("assistant", response_text)


# ===================== 总结 =====================

@warning_ignore("unused_parameter")
func _request_summary(is_forced: bool):
	if summary_http.get_http_client_status() != HTTPClient.STATUS_DISCONNECTED:
		print("已有总结请求在进行中，跳过")
		return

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
      "emotional_highlight": "如果事件中有特别的情感瞬间，写一句Yuki的内心独白，否则留空字符串",
      "verse_line": "用Yuki的语气，用一句话记录这个瞬间。要求：1) 第一人称；2) 有一个具体的感官细节（看到的、听到的、闻到的、触碰到的）；3) 不解释情感，只描述事实或动作；4) 15-30个字。例如：'哥哥帮我拧开了瓶盖，他掌心的温度留在了瓶身上。'"
    }
  ],
  "unfinished_events": [
    {
      "hook": "用Yuki的语气，简短描述这个未完成的话题",
      "last_emotion": "犹豫/期待/担心等",
      "pending_question": "Yuki可以向哥哥提出的关于这个话题的问题"
    }
  ],
  "event_linkages": [
    {
      "completed_event_summary": "本次总结中某个已完成事件的 summary",
      "ongoing_thread_summary": "如果是之前未完成事件的延续，简述这个事件线的主题，否则填空字符串",
      "is_completion": true/false,
      "is_interlude": true/false
    }
  ],
  "time_elapsed": "描述本次对话在剧情中过去了多久（如：几分钟 / 几小时 / 一天 / 三天 / 一周 等）",
  "ai_dimension_changes": [
    {
      "dimension": "trust/affection/intimacy/jealousy/certainty",
      "amount": -5到5之间的整数,
      "reason": "简短原因"
    }
  ],
  "standalone_interludes": [
    {
      "event_summary": "对应独立事件的 summary",
      "title_hint": "扉页标题建议（如'海边的那两天'）",
      "time_span": "时间跨度，如'两天''几天'"
    }
  ]
}

重要说明：
- completed_events 中的 facts 用于提取**长期、稳定的个人特质或偏好**。
  凡是因本次对话中的具体事件而产生的、可能随时间改变的情绪反应（如开心、难过、失望、讨厌、安心等），
  都不要作为长期事实存入 facts。这些属于情感波动，请放入 emotional_highlight 或直接忽略。
  只有 Yuki 或哥哥**长期稳定、不依赖特定事件的个人特质或偏好**（如“哥哥喜欢吃辣”“Yuki怕打雷”）才应记录为 facts。
- 如果新观察到的事实是对已有知识的补充或更新，请将旧信息和新信息整合写成完整的 value，确保不丢失已知信息。
- 当你发现本次总结的某个 completed_event 实际上是一个更早之前未完成事件的延续时，请在 event_linkages 中指明。
  ongoing_thread_summary 是对整个事件线的简短描述（例如“哥哥承诺带我去图书馆”）。
  如果该事件线在这一轮对话中彻底完成（如约定兑现），请将 is_completion 设为 true。
- 如果某个独立事件（未被 event_linkages 关联）明显构成了一个有始有终的完整经历，且时间跨度至少为“一天”或更多，
  请在 standalone_interludes 中列出。它将被生成为故事书的扉页。不要将单个瞬间或单次对话标记为扉页。
- is_interlude：如果完成的事件线是一段有明显时间跨度、且跨度内被多个对话填满的共同经历（如旅行、一起度过的几天），
  请将 is_interlude 设为 true。如果只是单个约定被兑现、中间没有互动填充，请不要标记为扉页。
- time_elapsed 根据对话内容判断本次对话在剧情世界中度过了多长时间，如“几分钟”“几小时”“一天”“三天”“一周”等。
- ai_dimension_changes 仅在对话中出现明显影响信任、亲近、亲密、占有、确信的事件时填写，否则留空数组。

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


func _on_summary_completed(_result, _response_code, _headers, body):
	if _result != HTTPRequest.RESULT_SUCCESS or _response_code != 200:
		print("总结请求失败")
		return

	var raw_text = body.get_string_from_utf8()
	print("========== 总结原始响应 ==========")
	print(raw_text)
	print("==================================")

	var outer_json = JSON.new()
	if outer_json.parse(raw_text) != OK:
		print("外层JSON解析失败")
		return

	var outer_data = outer_json.data
	if not (outer_data is Dictionary):
		print("错误：外层响应不是字典类型")
		return

	var choices = outer_data.get("choices", [])
	if choices.is_empty():
		print("错误：响应中没有 choices")
		return
	var content_str = choices[0].get("message", {}).get("content", "")
	if content_str.is_empty():
		print("错误：content 为空")
		return

	var inner_json = JSON.new()
	if inner_json.parse(content_str) != OK:
		print("错误：content 内部 JSON 解析失败")
		print("content 内容：", content_str)
		return

	var data = inner_json.data
	if not (data is Dictionary):
		print("错误：总结数据不是字典，类型是: ", typeof(data))
		return

	# 打印结构化总结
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
			if event.has("verse_line") and event["verse_line"] != "":
				print("  - 行句: ", event["verse_line"])
		print("-------------------------------")

	if data.has("unfinished_events"):
		print("---------- 未完成事件钩子 ----------")
		for ue in data["unfinished_events"]:
			if ue.has("hook") and ue["hook"] != "":
				print("钩子: ", ue["hook"])
		print("----------------------------------")

	# 关系维度处理
	var events = data.get("completed_events", [])
	if not events.is_empty():
		var dim_result = DimensionEngine.process_events(events)
		print("[ai_manager] 规则匹配维度变化: 成功 ", dim_result["applied_rules"].size(), " 条，未匹配 ", dim_result["unmatched_events"].size(), " 个事件")
		if not dim_result["unmatched_events"].is_empty() and data.has("ai_dimension_changes"):
			_apply_ai_dimension_changes(data["ai_dimension_changes"])

	# 为每个已完成事件直接生成行句（独立于事件追踪）
	for event in events:
		if event.has("verse_line") and event["verse_line"] != "":
			_save_verse(event["verse_line"])

	# 事件追踪处理（包含篇章/扉页判断）
	_process_event_linkages(data.get("event_linkages", []), events)
		# ★ 为独立事件生成篇章（未关联到任何进行中事件）
	for event in events:
		var is_linked = false
		for link in data.get("event_linkages", []):
			if link.get("completed_event_summary", "") == event.get("summary", ""):
				is_linked = true
				break
		if not is_linked and _should_generate_chapter(event, {}):
			_generate_standalone_chapter(event)

	# ★ 为独立事件生成扉页（AI 在 standalone_interludes 中标记）
	if data.has("standalone_interludes"):
		for interlude_info in data["standalone_interludes"]:
			var event_summary = interlude_info.get("event_summary", "")
			var title_hint = interlude_info.get("title_hint", "")
			# 找到对应的 completed_event
			var target_event = null
			for evt in events:
				if evt.get("summary", "") == event_summary:
					target_event = evt
					break
			if target_event:
				_generate_standalone_interlude(target_event, title_hint)

	# 存储记忆
	if data.has("completed_events"):
		for event in data["completed_events"]:
			if event.has("summary") and event["summary"] != "":
				MemoryManager.add_short_term_memory(event["summary"])
			if event.has("facts"):
				for fact in event["facts"]:
					MemoryManager.add_knowledge(fact["category"], fact["key"], fact["value"], fact.get("importance", 1))
		_trim_conversation()

	# 未完成事件钩子
	narrative_hooks.clear()
	if data.has("unfinished_events"):
		for ue in data["unfinished_events"]:
			narrative_hooks.append(ue)
			if ue.has("hook") and not ue["hook"].is_empty():
				MemoryManager.add_ongoing_event(ue["hook"], "", ue["hook"])

	# 剧情时间推进
	if data.has("time_elapsed") and not data["time_elapsed"].is_empty():
		StoryTimeManager.advance_time(data["time_elapsed"])

	print("[ai_manager] 总结处理完成")

func _generate_standalone_chapter(event: Dictionary):
	print("[EventTracker] 独立篇章生成：", event.get("summary", ""))
	var narrative = "事件摘要：" + event.get("summary", "") + "\n"
	if event.has("emotional_highlight") and event["emotional_highlight"] != "":
		narrative += "情感时刻：" + event["emotional_highlight"] + "\n"
	narrative += "当前时间：" + StoryTimeManager.get_formatted_date() + "\n"
	_request_chapter_generation(narrative, event.get("summary", ""))

func _generate_standalone_interlude(event: Dictionary, title_hint: String):
	print("[EventTracker] 独立扉页生成：", title_hint)
	var narrative = "一段经历：" + event.get("summary", "") + "\n"
	if event.has("emotional_highlight") and event["emotional_highlight"] != "":
		narrative += "情感时刻：" + event["emotional_highlight"] + "\n"
	narrative += "当前时间：" + StoryTimeManager.get_formatted_date() + "\n"
	_request_interlude_generation(narrative, title_hint)
# ===================== 事件链接与故事书生成 =====================

func _process_event_linkages(linkages: Array, completed_events: Array):
	for link in linkages:
		var completed_summary = link.get("completed_event_summary", "")
		var ongoing_summary = link.get("ongoing_thread_summary", "")
		var is_completion = link.get("is_completion", false)
		var is_interlude = link.get("is_interlude", false)

		if ongoing_summary.is_empty():
			continue

		var target_event = null
		for evt in completed_events:
			if evt.get("summary", "") == completed_summary:
				target_event = evt
				break
		if not target_event:
			continue

		var matched = MemoryManager.find_ongoing_event_by_summary(ongoing_summary)
		if not matched.is_empty():
			var existing_id = matched[0]["event_id"]
			MemoryManager.append_fragment_to_event(existing_id, completed_summary)
			if is_completion:
				var completed_evt = MemoryManager.complete_ongoing_event(existing_id)
				if not completed_evt.is_empty():
					# 判断生成篇章还是扉页
					if _should_generate_chapter(target_event, completed_evt):
						_generate_story_chapter(completed_evt, target_event)
					elif is_interlude and _should_generate_interlude(completed_evt):
						_generate_story_interlude(completed_evt)
		else:
			MemoryManager.add_ongoing_event(ongoing_summary, completed_summary, ongoing_summary)


@warning_ignore("unused_parameter")
func _should_generate_chapter(event: Dictionary, completed_evt: Dictionary) -> bool:
	# 篇章门禁：维度变化 + 情感高亮非空 + importance≥3
	if not event.has("emotional_highlight") or event["emotional_highlight"] == "":
		return false

	# 检查 facts 中是否有一条 importance >= 3
	var has_important_fact = false
	if event.has("facts"):
		for fact in event["facts"]:
			if fact.get("importance", 0) >= 3:
				has_important_fact = true
				break
	if not has_important_fact:
		return false

	# 检查是否触发了维度变化（通过 recent changes 判断，简化处理：只要事件存在就通过）
	# 实际维度变化在 process_events 中已应用，这里我们信任门禁
	return true


func _should_generate_interlude(completed_evt: Dictionary) -> bool:
	# 扉页门禁：时间跨度≥2天 且 fragment数量≥3
	var fragments = completed_evt.get("fragments", [])
	if fragments.size() < 3:
		return false

	# 检查时间跨度（通过 fragment 中的 timestamp 字段）
	# 简化处理：直接返回 true，让 AI 通过 is_interlude 字段控制
	return true


func _generate_story_chapter(completed_evt: Dictionary, target_event: Dictionary):
	print("[EventTracker] 事件完成，生成篇章：", completed_evt["thread_summary"])

	# 构建叙事上下文
	var narrative = "事件线：" + completed_evt["thread_summary"] + "\n"
	narrative += "事件碎片：\n"
	for frag in completed_evt["fragments"]:
		narrative += "- " + frag.get("summary", "") + "\n"
	if target_event.has("emotional_highlight") and target_event["emotional_highlight"] != "":
		narrative += "情感时刻：" + target_event["emotional_highlight"] + "\n"
	narrative += "当前时间：" + StoryTimeManager.get_formatted_date() + "\n"

	# 调用 AI 生成篇章
	_request_chapter_generation(narrative, completed_evt["thread_summary"])


func _generate_story_interlude(completed_evt: Dictionary):
	print("[EventTracker] 事件完成，生成扉页：", completed_evt["thread_summary"])

	# 构建叙事上下文
	var narrative = "一段共同经历：" + completed_evt["thread_summary"] + "\n"
	narrative += "经历中的点滴：\n"
	for frag in completed_evt["fragments"]:
		narrative += "- " + frag.get("summary", "") + "\n"
	narrative += "当前时间：" + StoryTimeManager.get_formatted_date() + "\n"

	# 调用 AI 生成扉页
	_request_interlude_generation(narrative, completed_evt["thread_summary"])


# ===================== 篇章 AI 生成 =====================

func _request_chapter_generation(narrative: String, title_hint: String):
	var prompt = """你是Yuki，正在写自己的故事书。请根据以下事件碎片，用你的视角写一章完整的回忆叙事。

要求：
1. 用一个有诗意的标题（如“樱花树下的约定”）
2. 以回忆的语气写，3-5句话
3. 包含时间感、地点感、和你的内心感受
4. 最后用一个有画面感的句子收尾（书签）

事件信息：
""" + narrative + """

输出JSON格式（不要其他内容）：
{
  "title": "章节标题",
  "content": "章节正文",
  "bookmark": "最动人的一句"
}"""

	var body = JSON.stringify({
		"model": GlobalConfig.MODEL_NAME,
		"messages": [{"role": "system", "content": prompt}],
		"temperature": 0.8,
		"max_tokens": 512,
		"response_format": {"type": "json_object"}
	})
	var headers = [
		"Content-Type: application/json",
		"Authorization: Bearer " + GlobalConfig.API_KEY
	]

	# 使用 summary_http 或新的 HTTPRequest 节点
	# 这里复用 summary_http，但需要小心回调冲突
	# 简单方案：使用临时的一次性回调
	var http = HTTPRequest.new()
	add_child(http)
	http.request_completed.connect(_on_chapter_generated.bind(http, title_hint))
	http.request(GlobalConfig.API_URL, headers, HTTPClient.METHOD_POST, body)


@warning_ignore("unused_parameter")
func _on_chapter_generated(_result, _response_code, _headers, body, http_node: HTTPRequest, title_hint: String):
	http_node.queue_free()

	if _result != HTTPRequest.RESULT_SUCCESS or _response_code != 200:
		print("[ChapterGen] 篇章生成失败")
		return

	var raw = body.get_string_from_utf8()
	var json = JSON.new()
	if json.parse(raw) != OK:
		return

	var outer = json.data
	if not (outer is Dictionary):
		return

	var choices = outer.get("choices", [])
	if choices.is_empty():
		return
	var content_str = choices[0].get("message", {}).get("content", "")
	if content_str.is_empty():
		return

	var inner = JSON.new()
	if inner.parse(content_str) != OK:
		return

	var chapter_data = inner.data
	if not (chapter_data is Dictionary):
		return

	# 保存篇章
	_save_chapter(chapter_data)


func _save_chapter(chapter_data: Dictionary):
	var chapter = {
		"id": "ch_" + str(Time.get_unix_time_from_system()),
		"title": chapter_data.get("title", "未命名"),
		"content": chapter_data.get("content", ""),
		"bookmark": chapter_data.get("bookmark", ""),
		"time_sense": StoryTimeManager.get_formatted_date(),
		"created_at": StoryTimeManager.get_formatted_date()
	}

	var chapters = _load_json_array(CHAPTERS_FILE)
	chapters.append(chapter)
	_save_json(CHAPTERS_FILE, chapters)
	print("[Storybook] 篇章已保存：", chapter["title"])


# ===================== 扉页 AI 生成 =====================

func _request_interlude_generation(narrative: String, title_hint: String):
	var prompt = """你是Yuki，正在写自己的故事书。请根据以下一段共同经历的碎片，写一个简短的“扉页”回顾。

要求：
1. 用一个简洁的标题（如“海边的那几天”）
2. 以回忆的语气写，2-3句话
3. 写出这段时间的整体感受，而不是逐条复述事件
4. 结尾有一句柔和的总结

事件信息：
""" + narrative + """

输出JSON格式（不要其他内容）：
{
  "title": "扉页标题",
  "content": "扉页正文"
}"""

	var body = JSON.stringify({
		"model": GlobalConfig.MODEL_NAME,
		"messages": [{"role": "system", "content": prompt}],
		"temperature": 0.7,
		"max_tokens": 384,
		"response_format": {"type": "json_object"}
	})
	var headers = [
		"Content-Type: application/json",
		"Authorization: Bearer " + GlobalConfig.API_KEY
	]

	var http = HTTPRequest.new()
	add_child(http)
	http.request_completed.connect(_on_interlude_generated.bind(http, title_hint))
	http.request(GlobalConfig.API_URL, headers, HTTPClient.METHOD_POST, body)


@warning_ignore("unused_parameter")
func _on_interlude_generated(_result, _response_code, _headers, body, http_node: HTTPRequest, title_hint: String):
	http_node.queue_free()

	if _result != HTTPRequest.RESULT_SUCCESS or _response_code != 200:
		print("[InterludeGen] 扉页生成失败")
		return

	var raw = body.get_string_from_utf8()
	var json = JSON.new()
	if json.parse(raw) != OK:
		return

	var outer = json.data
	if not (outer is Dictionary):
		return

	var choices = outer.get("choices", [])
	if choices.is_empty():
		return
	var content_str = choices[0].get("message", {}).get("content", "")
	if content_str.is_empty():
		return

	var inner = JSON.new()
	if inner.parse(content_str) != OK:
		return

	var interlude_data = inner.data
	if not (interlude_data is Dictionary):
		return

	_save_interlude(interlude_data)


func _save_interlude(interlude_data: Dictionary):
	var interlude = {
		"id": "il_" + str(Time.get_unix_time_from_system()),
		"title": interlude_data.get("title", "未命名"),
		"content": interlude_data.get("content", ""),
		"time_sense": StoryTimeManager.get_formatted_date(),
		"created_at": StoryTimeManager.get_formatted_date()
	}

	var interludes = _load_json_array(INTERLUDES_FILE)
	interludes.append(interlude)
	_save_json(INTERLUDES_FILE, interludes)
	print("[Storybook] 扉页已保存：", interlude["title"])


# ===================== 行句存储 =====================

func _save_verse(verse_line: String):
	var verse = {
		"id": "v_" + str(Time.get_unix_time_from_system()),
		"date": StoryTimeManager.get_formatted_date(),
		"content": verse_line,
		"created_at": StoryTimeManager.get_formatted_date()
	}

	var verses = _load_json_array(VERSES_FILE)
	verses.append(verse)
	_save_json(VERSES_FILE, verses)
	print("[Storybook] 行句已保存：", verse_line)


# ===================== JSON 辅助 =====================

func _load_json_array(file_path: String) -> Array:
	if FileAccess.file_exists(file_path):
		var file = FileAccess.open(file_path, FileAccess.READ)
		var content = file.get_as_text()
		file.close()
		var json = JSON.new()
		if json.parse(content) == OK and json.data is Array:
			return json.data
	return []


func _save_json(file_path: String, data):
	var file = FileAccess.open(file_path, FileAccess.WRITE)
	file.store_string(JSON.stringify(data))
	file.close()


# ===================== 维度变化 =====================

func _apply_ai_dimension_changes(changes: Array):
	if changes.is_empty():
		return
	for change in changes:
		var dim = change.get("dimension", "")
		var amount = change.get("amount", 0)
		if dim in DimensionEngine.dimensions:
			var old = DimensionEngine.dimensions[dim]
			DimensionEngine.dimensions[dim] = clamp(old + amount, 0, 100)
			print("[ai_manager] AI维度变化: ", dim, " ", amount)
	DimensionEngine._save_snapshot()


# ===================== 强制总结 =====================

func _force_summarize():
	_request_summary(true)
	await get_tree().create_timer(2.0).timeout
	@warning_ignore("integer_division")
	var to_remove = conversation_context.messages.size() / 2
	for i in range(to_remove):
		if not conversation_context.messages.is_empty():
			conversation_context.messages.pop_front()
	if narrative_hooks.is_empty():
		narrative_hooks.append({"hook": "我们刚才聊到一半，突然中断了...", "pending_question": "哥哥你之前想说什么来着？"})


func _trim_conversation():
	var keep = 3 * 2
	while conversation_context.messages.size() > keep:
		conversation_context.messages.pop_front()
	context_trimmed.emit()


# ===================== 上下文持久化 =====================

func save_context():
	var ctx_array = conversation_context.get_context_array()
	var file = FileAccess.open(CONTEXT_BACKUP_FILE, FileAccess.WRITE)
	file.store_string(JSON.stringify(ctx_array))
	file.close()
	print("[ai_manager] 对话上下文已保存到 ", CONTEXT_BACKUP_FILE)


func load_context() -> bool:
	if not FileAccess.file_exists(CONTEXT_BACKUP_FILE):
		return false

	var file = FileAccess.open(CONTEXT_BACKUP_FILE, FileAccess.READ)
	var content = file.get_as_text()
	file.close()

	var json = JSON.new()
	if json.parse(content) == OK and json.data is Array:
		for item in json.data:
			if item is Dictionary and item.has("role") and item.has("content"):
				conversation_context.add_message(item["role"], item["content"])
		print("[ai_manager] 已恢复上次中断的对话上下文")
		DirAccess.remove_absolute(CONTEXT_BACKUP_FILE)
		return true

	return false

# 构建当前剧情时间的世界设定文本
func _build_time_context() -> String:
	var st = StoryTimeManager
	var ctx = "【当前时间】\n"
	ctx += "今天是" + st.get_formatted_date() + "。"
	ctx += "每5天为一旬，旬日名称依次为：" + ", ".join(st.xun_day_names) + "。"
	ctx += "每月固定30天，每年12个月，无闰年或大小月。"
	if st.is_rest_day():
		ctx += "今天是休息日（" + st.xun_day_names[st.xun_day - 1] + "）。"
	else:
		var next_rest = _get_next_rest_day_name()
		if next_rest != "":
			ctx += "下一个休息日是" + next_rest + "。"
	return ctx

# 获取下一个休息日的名称
func _get_next_rest_day_name() -> String:
	var st = StoryTimeManager
	for offset in range(1, 6):
		var check_day = (st.xun_day - 1 + offset) % 5 + 1
		if st.rest_days.has(check_day):
			return str(st.xun_day_names[check_day - 1])
	return ""
