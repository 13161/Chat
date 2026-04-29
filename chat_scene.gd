# chat_scene.gd
# 主场景脚本：管理聊天界面、用户输入、AI交互与会话控制
# v2 - 全屏视觉小说风格：左立绘 + 底半透明对话面板
extends Control

# 节点引用
@onready var message_input: LineEdit = $DialoguePanel/VBox/InputArea/MessageInput
@onready var message_list: VBoxContainer = $DialoguePanel/VBox/MessageScroll/MessageList
@onready var background: TextureRect = $Background
@onready var character_sprite: TextureRect = $CharacterArea/CharacterSprite
@onready var dialogue_panel: PanelContainer = $DialoguePanel

# 变量
var ai_manager: Node
var yuki_bubble_color: Color = Color(1.0, 0.88, 0.90)   # 默认浅粉

# 对话框拖拽调整
var _is_resizing: bool = false
var _drag_start_y: float = 0.0
var _drag_start_panel_top: float = 0.0

# 默认资源
const DEFAULT_PORTRAIT = "res://character/1.png"
const DEFAULT_BG_COLOR = Color(0.96, 0.94, 0.92)  # 暖灰白 #f5f0eb


# ------------------------------------------------------------
# 初始化
# ------------------------------------------------------------
func _ready():
	# 加载人设配置
	var loader = CharacterLoader.new()
	if loader.load_profile():
		yuki_bubble_color = loader.get_bubble_color()
		print("[ChatScene] 气泡颜色已应用：", yuki_bubble_color)
	else:
		print("[ChatScene] 人设加载失败，使用默认气泡颜色")

	# 加载立绘
	_load_portrait(loader)

	# 加载背景
	_load_background(loader)

	# 初始化 AI Manager
	ai_manager = $AIManager
	ai_manager.ai_response_received.connect(_on_ai_response)
	message_input.text_submitted.connect(_on_message_submitted)

	# 连接"结束对话"按钮
	var end_btn = $DialoguePanel/VBox/InputArea/EndSessionButton as Button
	if end_btn:
		end_btn.pressed.connect(_on_end_session_pressed)

	# 连接"故事书"按钮
	var story_btn = $DialoguePanel/VBox/InputArea/StorybookButton as Button
	if story_btn:
		story_btn.pressed.connect(_open_storybook)
		story_btn.flat = true
		story_btn.add_theme_font_size_override("font_size", 20)

	# 确保 MessageList 的对齐方式正确
	message_list.alignment = BoxContainer.ALIGNMENT_BEGIN

	# 设置对话框拖拽调整
	_setup_resize_handle()

	# 尝试恢复上次中断的对话上下文
	var has_restored = ai_manager.load_context()

	# 如果恢复了上下文，重新创建消息气泡
	if has_restored:
		_restore_message_bubbles()
		print("[ChatScene] 已恢复消息气泡")

	# 确保滚动到顶部（第一轮对话）
	await get_tree().process_frame
	_scroll_to_top()


# ------------------------------------------------------------
# 立绘与背景加载
# ------------------------------------------------------------
func _load_portrait(loader: CharacterLoader):
	var path = loader.get_portrait_path()
	if path.is_empty():
		path = DEFAULT_PORTRAIT

	if ResourceLoader.exists(path):
		var tex = load(path)
		if tex is Texture2D:
			character_sprite.texture = tex
			print("[ChatScene] 立绘已加载：", path)
		else:
			print("[ChatScene] 立绘加载失败，非Texture2D：", path)
	else:
		print("[ChatScene] 立绘文件不存在：", path)


func _load_background(loader: CharacterLoader):
	var path = loader.get_background_path()
	if not path.is_empty() and ResourceLoader.exists(path):
		var tex = load(path)
		if tex is Texture2D:
			background.texture = tex
			print("[ChatScene] 背景图已加载：", path)
			return
		else:
			print("[ChatScene] 背景图加载失败，非Texture2D：", path)

	# 无背景图时使用纯色
	background.texture = null
	var style = StyleBoxFlat.new()
	style.bg_color = DEFAULT_BG_COLOR
	background.add_theme_stylebox_override("normal", style)
	print("[ChatScene] 使用默认纯色背景")


func update_portrait(texture_path: String):
	if ResourceLoader.exists(texture_path):
		character_sprite.texture = load(texture_path)
		print("[ChatScene] 立绘已更新：", texture_path)


# ------------------------------------------------------------
# 对话框拖拽调整
# ------------------------------------------------------------
func _setup_resize_handle():
	var handle = $ResizeHandle as Control
	if not handle:
		return

	# 设置手柄光标为上下调整箭头
	handle.mouse_default_cursor_shape = Control.CURSOR_VSIZE
	handle.mouse_filter = Control.MOUSE_FILTER_STOP

	# 手柄变透明但可交互
	var style = StyleBoxFlat.new()
	style.bg_color = Color(1, 1, 1, 0.0)
	handle.add_theme_stylebox_override("panel", style)

func _process(_delta):
	# 处理拖拽调整对话框高度
	if _is_resizing:
		var mouse_y = get_global_mouse_position().y
		var viewport_h = get_viewport_rect().size.y
		# 最小100px，最大留50px给顶部
		var min_h = 100.0
		var max_h = viewport_h - 50.0
		var new_h = clamp(viewport_h - mouse_y, min_h, max_h)

		# 更新 DialoguePanel 的 offset_top
		dialogue_panel.offset_top = -new_h

		# 更新 ResizeHandle 位置（在面板上方8px）
		var handle = $ResizeHandle as Control
		if handle:
			handle.offset_top = -(new_h + 8.0)
			handle.offset_bottom = -new_h

		# 立绘区域保持固定不动（底部对齐，高度不变）


# ------------------------------------------------------------
# 故事书
# ------------------------------------------------------------
func _open_storybook():
	print("📖 故事书按钮被点击")

	if has_node("StorybookUI"):
		var ui = get_node("StorybookUI")
		ui.visible = not ui.visible
		if ui.visible:
			print("故事书已显示")
			if ui.has_method("_populate"):
				ui._populate()
		else:
			print("故事书已隐藏")
	else:
		print("正在创建故事书界面...")
		var storybook_scene = load("res://storybook_ui.tscn")
		if storybook_scene == null:
			print("错误：无法加载场景文件")
			return

		var ui = storybook_scene.instantiate()
		ui.name = "StorybookUI"
		ui.set_anchors_preset(Control.PRESET_CENTER)
		add_child(ui)
		print("故事书界面已创建并显示")


# ------------------------------------------------------------
# 用户交互
# ------------------------------------------------------------
func _on_send_button_pressed():
	_send_message()

func _on_message_submitted(_text: String):
	_send_message()

func _input(event: InputEvent):
	if event is InputEventMouseButton:
		var mb = event as InputEventMouseButton
		var handle = $ResizeHandle as Control
		if not handle:
			return

		if mb.button_index == MOUSE_BUTTON_LEFT:
			if mb.pressed:
				# 检查鼠标是否在 ResizeHandle 区域
				if handle.get_global_rect().has_point(get_global_mouse_position()):
					_is_resizing = true
					_drag_start_y = get_global_mouse_position().y
					_drag_start_panel_top = dialogue_panel.offset_top
					get_viewport().set_input_as_handled()
			else:
				if _is_resizing:
					_is_resizing = false
					get_viewport().set_input_as_handled()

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
	var end_btn = $DialoguePanel/VBox/InputArea/EndSessionButton as Button
	if end_btn:
		end_btn.disabled = true

	if ai_manager.conversation_context.messages.is_empty():
		_create_system_bubble("📭 当前没有新的对话需要保存。")
		if end_btn:
			end_btn.disabled = false
		return

	var remaining = message_input.text.strip_edges()
	if remaining != "":
		ai_manager.send_message(remaining)
		message_input.clear()
		await get_tree().create_timer(1.5).timeout

	await ai_manager._force_summarize()
	MemoryManager._save_ongoing_events()
	ai_manager.save_context()

	_clear_message_list()

	print("[Session] 保存完成，可安全关闭程序。")
	_create_system_bubble("👍 当前进度已保存，你可以关闭程序了。重新启动时将自动恢复对话。")

	if end_btn:
		end_btn.disabled = false

func _clear_message_list():
	print("[UI] 清空消息列表并重新创建 MessageList...")

	var scroll = message_list.get_parent() as ScrollContainer
	if not scroll:
		push_error("[UI] 无法找到 MessageScroll！")
		return

	message_list.queue_free()
	await get_tree().process_frame

	var new_list = VBoxContainer.new()
	new_list.name = "MessageList"
	new_list.clip_contents = true
	new_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	new_list.size_flags_vertical = Control.SIZE_EXPAND_FILL
	new_list.alignment = BoxContainer.ALIGNMENT_BEGIN

	scroll.add_child(new_list)
	message_list = new_list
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
	container.modulate.a = 0.0

	var bubble = PanelContainer.new()
	bubble.theme = bubble_theme
	bubble.size_flags_horizontal = Control.SIZE_SHRINK_END
	bubble.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	bubble.custom_minimum_size.x = actual_text_width + 24
	bubble.pivot_offset = Vector2(20, bubble.size.y / 2)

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

func _restore_message_bubbles():
	print("[ChatScene] 恢复消息气泡...")

	for child in message_list.get_children():
		child.queue_free()

	await get_tree().process_frame

	var messages = ai_manager.conversation_context.get_context_array()
	for msg in messages:
		if msg is Dictionary and msg.has("role") and msg.has("content"):
			var role = msg["role"]
			var content = msg["content"]
			if role == "system":
				continue
			var is_yuki = (role == "assistant")
			_create_bubble(content, is_yuki)

	await get_tree().process_frame
	_scroll_to_bottom()

func _scroll_to_top():
	await get_tree().process_frame
	var scroll = message_list.get_parent() as ScrollContainer
	if scroll:
		scroll.scroll_vertical = 0
