# chat_scene.gd
# 主场景脚本：管理聊天界面、用户输入、AI交互与会话控制
extends Node2D

# 节点引用
@onready var message_input: LineEdit = $UIContainer/Panel/InputArea/MessageInput
@onready var message_list: VBoxContainer = $UIContainer/Panel/MessageScroll/MessageList

# 变量
var ai_manager: Node
var yuki_bubble_color: Color = Color(1.0, 0.88, 0.90)   # 默认浅粉


# ------------------------------------------------------------
# 初始化
# ------------------------------------------------------------
func _ready():
	# 加载人设颜色
	var loader = CharacterLoader.new()
	if loader.load_profile():
		yuki_bubble_color = loader.get_bubble_color()
		print("[ChatScene] 气泡颜色已应用：", yuki_bubble_color)
	else:
		print("[ChatScene] 人设加载失败，使用默认气泡颜色")

	ai_manager = $AIManager
	ai_manager.ai_response_received.connect(_on_ai_response)
	message_input.text_submitted.connect(_on_message_submitted)

	# ★ 连接"结束对话"按钮
	var end_btn = $UIContainer/Panel/InputArea/EndSessionButton as Button
	if end_btn:
		end_btn.pressed.connect(_on_end_session_pressed)

	# ★ 确保 MessageList 的对齐方式正确
	message_list.alignment = BoxContainer.ALIGNMENT_BEGIN

	# ★ 尝试恢复上次中断的对话上下文
	var has_restored = ai_manager.load_context()

	# ★ 如果恢复了上下文，重新创建消息气泡
	if has_restored:
		_restore_message_bubbles()
		print("[ChatScene] 已恢复消息气泡")

	# 确保滚动到顶部（第一轮对话）
	await get_tree().process_frame
	_scroll_to_top()
	var input_area = $UIContainer/Panel/InputArea as HBoxContainer
	if input_area:
		var story_btn = Button.new()
		story_btn.text = "📖"
		story_btn.flat = true
		story_btn.add_theme_font_size_override("font_size", 20)
		story_btn.pressed.connect(_open_storybook)
		# 将按钮插入到 SendButton 之前
		var send_btn = input_area.get_node("SendButton")
		if send_btn:
			input_area.add_child(story_btn)
			input_area.move_child(story_btn, send_btn.get_index())
		else:
			input_area.add_child(story_btn)

# 在 chat_scene.gd 中添加此函数（放在文件末尾或任意位置）
func _open_storybook():
	print("📖 故事书按钮被点击")

	# 检查 StorybookUI 是否已存在
	if has_node("StorybookUI"):
		var ui = get_node("StorybookUI")
		# 切换可见性
		ui.visible = not ui.visible
		if ui.visible:
			print("故事书已显示")
			# 通知 StorybookUI 刷新内容
			if ui.has_method("_populate"):
				ui._populate()
		else:
			print("故事书已隐藏")
	else:
		# 第一次打开，实例化场景
		print("正在创建故事书界面...")
		var storybook_scene = load("res://storybook_ui.tscn")
		if storybook_scene == null:
			print("错误：无法加载场景文件")
			return

		var ui = storybook_scene.instantiate()
		ui.name = "StorybookUI"
		ui.set_anchors_preset(Control.PRESET_FULL_RECT)
		add_child(ui)
		print("故事书界面已创建并显示")

# ------------------------------------------------------------
# 用户交互
# ------------------------------------------------------------
func _on_send_button_pressed():
	_send_message()

func _on_message_submitted(_text: String):
	_send_message()

func _send_message():
	var text = message_input.text.strip_edges()
	if text == "":
		return
	_create_bubble(text, false)
	message_input.clear()
	ai_manager.send_message(text)

func _on_ai_response(response_text: String):
	_create_bubble(response_text, true)


# ------------------------------------------------------------
# 中断会话：总结 + 保存
# ------------------------------------------------------------
func _on_end_session_pressed():
	print("[Session] 用户请求中断会话...")
	var end_btn = $UIContainer/Panel/InputArea/EndSessionButton as Button
	if end_btn:
		end_btn.disabled = true

	# 如果没有任何对话内容，不执行总结
	if ai_manager.conversation_context.messages.is_empty():
		_create_system_bubble("📭 当前没有新的对话需要保存。")
		if end_btn:
			end_btn.disabled = false
		return

	# 先发送输入框中剩余的文字（如果有）
	var remaining = message_input.text.strip_edges()
	if remaining != "":
		ai_manager.send_message(remaining)
		message_input.clear()
		await get_tree().create_timer(1.5).timeout

	# 强制总结并保存
	await ai_manager._force_summarize()
	MemoryManager._save_ongoing_events()
	ai_manager.save_context()

	# ★ 清空消息列表（UI 节点）
	_clear_message_list()

	print("[Session] 保存完成，可安全关闭程序。")
	_create_system_bubble("👍 当前进度已保存，你可以关闭程序了。重新启动时将自动恢复对话。")

	# 重新启用按钮，允许下次继续使用
	if end_btn:
		end_btn.disabled = false

# ★ 清空消息列表（完全重新创建 MessageList 以避免布局状态残留）
func _clear_message_list():
	print("[UI] 清空消息列表并重新创建 MessageList...")

	var scroll = message_list.get_parent() as ScrollContainer
	if not scroll:
		push_error("[UI] 无法找到 MessageScroll！")
		return

	# 1. 删除旧的 MessageList
	message_list.queue_free()

	# 2. 等待一帧，确保旧节点被完全删除
	await get_tree().process_frame

	# 3. 创建全新的 MessageList
	var new_list = VBoxContainer.new()
	new_list.name = "MessageList"
	new_list.clip_contents = true
	new_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	new_list.size_flags_vertical = Control.SIZE_EXPAND_FILL
	new_list.alignment = BoxContainer.ALIGNMENT_BEGIN

	# 4. 添加到 MessageScroll
	scroll.add_child(new_list)

	# 5. 更新脚本中的引用
	message_list = new_list

	# 6. 重置滚动位置
	scroll.scroll_vertical = 0

	print("[UI] MessageList 已重新创建，alignment=", new_list.alignment)


# ------------------------------------------------------------
# 气泡与UI辅助
# ------------------------------------------------------------
func _create_bubble(text: String, is_yuki: bool):
	var font = ThemeDB.fallback_font
	var font_size = 16
	var max_text_width = 280

	var single_line_width = font.get_string_size(text, font_size).x
	var actual_text_width: float = min(single_line_width, max_text_width)

	const BUBBLE_THEME = preload("res://Resources/bubble_theme.tres")
	var bubble_theme: Theme = BUBBLE_THEME.duplicate()

	if is_yuki:
		bubble_theme.set_stylebox("panel", "PanelContainer", _create_panel_style(yuki_bubble_color))
	else:
		bubble_theme.set_stylebox("panel", "PanelContainer", _create_panel_style(Color(0.68, 0.85, 1.0)))
	bubble_theme.set_color("font_color", "Label", Color(0.2, 0.2, 0.2))

	var container = HBoxContainer.new()
	container.size_flags_horizontal = Control.SIZE_FILL
	container.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	container.modulate.a = 0.0  # 初始透明，用于淡入动画

	var bubble = PanelContainer.new()
	bubble.theme = bubble_theme
	bubble.size_flags_horizontal = Control.SIZE_SHRINK_END
	bubble.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	bubble.custom_minimum_size.x = actual_text_width + 24
	bubble.pivot_offset = Vector2(20, bubble.size.y / 2)  # 设置变形中心点

	var label = RichTextLabel.new()
	label.bbcode_enabled = true
	label.fit_content = true
	label.scroll_active = false
	label.size_flags_horizontal = Control.SIZE_SHRINK_END
	label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	label.custom_minimum_size.x = actual_text_width
	label.text = "[color=#333333]" + text + "[/color]"

	bubble.add_child(label)
	container.add_child(bubble)

	# 添加淡入 + 轻微缩放动画
	var tween = container.create_tween()
	tween.set_parallel(true)
	tween.tween_property(container, "modulate:a", 1.0, 0.3).set_trans(Tween.TRANS_CUBIC)
	tween.tween_property(bubble, "scale", Vector2(1.0, 1.0), 0.3).from(Vector2(0.8, 0.8)).set_trans(Tween.TRANS_BACK)

	if is_yuki:
		container.alignment = BoxContainer.ALIGNMENT_BEGIN
	else:
		container.alignment = BoxContainer.ALIGNMENT_END

	message_list.add_child(container)
	_scroll_to_bottom()

func _create_panel_style(color: Color) -> StyleBoxFlat:
	var style = StyleBoxFlat.new()
	style.bg_color = color
	style.set_corner_radius_all(12)
	style.content_margin_left = 12
	style.content_margin_right = 12
	style.content_margin_top = 8
	style.content_margin_bottom = 8
	return style

func _scroll_to_bottom():
	await get_tree().process_frame
	var scroll = message_list.get_parent() as ScrollContainer
	if scroll:
		var v_scroll = scroll.get_v_scroll_bar()
		scroll.scroll_vertical = v_scroll.max_value

# ★ 显示系统提示（灰色气泡，居中）
func _create_system_bubble(text: String):
	var label = RichTextLabel.new()
	label.bbcode_enabled = true
	label.fit_content = true
	label.text = "[color=#888888][i]" + text + "[/i][/color]"
	var container = HBoxContainer.new()
	container.size_flags_horizontal = Control.SIZE_FILL
	container.alignment = BoxContainer.ALIGNMENT_CENTER
	container.add_child(label)
	message_list.add_child(container)
	_scroll_to_bottom()

# ★ 恢复消息气泡（从 conversation_context 恢复 UI）
func _restore_message_bubbles():
	print("[ChatScene] 恢复消息气泡...")

	# 清空现有气泡（除了系统消息）
	for child in message_list.get_children():
		child.queue_free()

	await get_tree().process_frame

	# 从 conversation_context 重新创建气泡
	var messages = ai_manager.conversation_context.get_context_array()
	for msg in messages:
		if msg is Dictionary and msg.has("role") and msg.has("content"):
			var role = msg["role"]
			var content = msg["content"]

			# 跳过 system 消息（不显示为气泡）
			if role == "system":
				continue

			# 创建气泡
			var is_yuki = (role == "assistant")
			_create_bubble(content, is_yuki)

	# 滚动到底部（显示最新消息）
	await get_tree().process_frame
	_scroll_to_bottom()

# ★ 滚动到顶部
func _scroll_to_top():
	await get_tree().process_frame
	var scroll = message_list.get_parent() as ScrollContainer
	if scroll:
		scroll.scroll_vertical = 0
