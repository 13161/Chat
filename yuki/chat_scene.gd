# chat_scene.gd
# 主场景脚本：管理整个聊天界面，包括消息的创建、显示、用户输入处理和AI交互
extends Node2D

# ============================================================================
# 节点引用 - @onready 确保在场景加载完毕后才获取节点，避免空指针错误
# ============================================================================

# 用户消息输入框引用，路径从当前节点开始查找
@onready var message_input: LineEdit = $UIContainer/Panel/InputArea/MessageInput

# 消息列表容器引用，所有聊天气泡都会被添加到这个VBoxContainer中
@onready var message_list: VBoxContainer = $UIContainer/Panel/MessageScroll/MessageList

# ============================================================================
# 变量声明
# ============================================================================

# AI管理器引用，负责与DeepSeek API通信
var ai_manager: Node

# ============================================================================
# 颜色常量定义 - 集中管理所有UI颜色，方便统一修改
# ============================================================================

# Yuki气泡的背景颜色（浅粉色，RGBA格式，值范围0.0~1.0）
const YUKI_BUBBLE_COLOR = Color(0.224, 0.0, 0.079, 1.0)

# 用户气泡的背景颜色（浅蓝色）
const USER_BUBBLE_COLOR = Color(0.68, 0.85, 1.0)

# Yuki气泡中的文字颜色（粉红色调）
const YUKI_TEXT_COLOR = Color(0.902, 0.111, 0.484, 1.0)

# 用户气泡中的文字颜色（深灰色，确保浅蓝背景上可读）
const USER_TEXT_COLOR = Color(0.2, 0.2, 0.2)

# 气泡四个角的圆角半径，单位是像素
const BUBBLE_RADIUS = 12

# ============================================================================
# 生命周期函数 - 场景加载完成后自动调用，只执行一次
# ============================================================================
func _ready():
	# 获取场景树中的AIManager节点
	ai_manager = $AIManager

	# 连接信号：当AI返回回复时，调用_on_ai_response函数处理
	ai_manager.ai_response_received.connect(_on_ai_response)

	# 连接信号：用户在输入框按回车键时，调用_on_message_submitted函数处理
	# text_submitted信号会自动传递输入的文本内容
	message_input.text_submitted.connect(_on_message_submitted)
	## 在 _ready() 函数的最后加上这一行
	#MemoryManager.add_short_term_memory("哥哥早上告诉我他最喜欢吃冰激凌")
# ============================================================================
# 用户交互处理函数
# ============================================================================

# 发送按钮被点击时的回调函数
func _on_send_button_pressed():
	# 调用统一的发送逻辑
	_send_message()

# 用户在输入框按回车键时的回调函数
# 参数_text：用户输入的文本内容（由text_submitted信号自动传递）
func _on_message_submitted(_text: String):
	# 调用统一的发送逻辑（注：这里直接调用_send_message从输入框读取文本，
	# 因此参数_text虽然接收了但实际上未使用，用下划线前缀表示）
	_send_message()

# ============================================================================
# 核心发送逻辑
# ============================================================================
func _send_message():
	# 获取输入框文本，strip_edges()移除首尾空格和换行符
	var text = message_input.text.strip_edges()

	# 如果处理后的文本为空字符串，则不发送
	if text == "":
		return

	# 创建用户的气泡，第二个参数false表示这是用户的消息（蓝色气泡）
	_create_bubble(text, false)

	# 清空输入框，准备下一次输入
	message_input.clear()

	# 将用户消息发送给AI管理器处理
	ai_manager.send_message(text)

# ============================================================================
# AI回复处理
# ============================================================================

# 收到AI回复时的回调函数
# 参数response_text：AI返回的回复文本（由ai_response_received信号传递）
func _on_ai_response(response_text: String):
	# 创建Yuki的气泡，第二个参数true表示这是Yuki的消息（粉色气泡）
	_create_bubble(response_text, true)

# ============================================================================
# 气泡创建函数 - 整个聊天界面的核心
# ============================================================================

# 参数：
#   text    - 要显示的消息文本
#   is_yuki - true表示这是Yuki的消息，false表示用户的消息
func _create_bubble(text: String, is_yuki: bool):
	# ======================================================================
	# 步骤1：精确计算文字在屏幕上会占用多少像素宽度
	# 这样我们可以预先知道气泡需要多大，而不依赖Godot的自动布局猜测
	# ======================================================================

	# 获取当前主题的默认字体，用于文字宽度计算
	var font = ThemeDB.fallback_font

	# Godot默认UI字体大小是16像素
	var font_size = 16

	# 气泡内文字的最大显示宽度，超过此宽度时文字会自动换行
	var max_text_width = 280

	# 使用TextServer精确计算：如果所有文字放在一行，宽度是多少像素
	# get_string_size()返回一个Vector2，.x获取宽度分量
	var single_line_width = font.get_string_size(text, font_size).x

	# 根据计算结果决定实际使用的文字区域宽度
	var actual_text_width: float
	if single_line_width > max_text_width:
		# 情况A：长文本 - 一行放不下，限制宽度为最大值，让文字自动换行
		actual_text_width = max_text_width
	else:
		# 情况B：短文本 - 一行能放下，让气泡紧贴文字，不浪费空间
		actual_text_width = single_line_width

	# ======================================================================
	# 步骤2：加载并复制预制主题资源
	# ======================================================================

	# preload在编译时加载资源，不会在每次调用时读磁盘，性能更好
	const BUBBLE_THEME = preload("res://Resources/bubble_theme.tres")

	# duplicate()创建主题的独立副本，这样修改不会影响原始文件
	# 每个气泡有自己的主题实例，可以有不同的颜色
	var bubble_theme: Theme = BUBBLE_THEME.duplicate()

	# 根据消息发送者设置不同的气泡背景色和文字色
	if is_yuki:
		# Yuki的气泡：浅粉色背景，深灰色文字
		bubble_theme.set_stylebox("panel", "PanelContainer", _create_panel_style(Color(1.0, 0.88, 0.90)))
		bubble_theme.set_color("font_color", "Label", Color(0.2, 0.2, 0.2))
	else:
		# 用户的气泡：浅蓝色背景，深灰色文字
		bubble_theme.set_stylebox("panel", "PanelContainer", _create_panel_style(Color(0.68, 0.85, 1.0)))
		bubble_theme.set_color("font_color", "Label", Color(0.2, 0.2, 0.2))

	# ======================================================================
	# 步骤3：创建最外层水平容器
	# ======================================================================

	# HBoxContainer按水平方向排列其子节点
	var container = HBoxContainer.new()

	# 水平方向：填满父级（MessageList）的整个宽度
	# 这是气泡能靠左或靠右的关键——只有容器够宽，对齐才有意义
	container.size_flags_horizontal = Control.SIZE_FILL

	# 垂直方向：高度由内部子节点（气泡）的实际高度决定
	container.size_flags_vertical = Control.SIZE_SHRINK_BEGIN

	# ======================================================================
	# 步骤4：创建气泡的面板容器
	# ======================================================================

	# PanelContainer是一个能显示背景样式的容器，且能自动适应子节点大小
	var bubble = PanelContainer.new()

	# 应用之前配置好的主题（背景色、圆角、文字颜色都在主题里定义）
	bubble.theme = bubble_theme

	# 水平方向：收缩到刚好包住内容（不拉伸填满）
	bubble.size_flags_horizontal = Control.SIZE_SHRINK_END

	# 垂直方向：在容器中垂直居中
	bubble.size_flags_vertical = Control.SIZE_SHRINK_CENTER

	# 手动设置气泡的最小宽度 = 文字宽度 + 左右内边距（12+12=24像素）
	# 这个计算确保了气泡刚好包裹文字，不多不少
	bubble.custom_minimum_size.x = actual_text_width + 24

	# ======================================================================
	# 步骤5：创建富文本标签
	# ======================================================================

	# RichTextLabel支持BBCode标记，可以方便地设置文字颜色
	var label = RichTextLabel.new()

	# 启用BBCode解析，这样[color=...]标签才会生效
	label.bbcode_enabled = true

	# 开启自适应内容尺寸
	label.fit_content = true

	# 禁用内部滚动（我们只需要显示文字，不需要标签自己滚动）
	label.scroll_active = false

	# 水平方向：收缩到内容大小
	label.size_flags_horizontal = Control.SIZE_SHRINK_END

	# 垂直方向：在父容器中垂直居中
	label.size_flags_vertical = Control.SIZE_SHRINK_CENTER

	# 设置标签的最小宽度为计算好的文字宽度
	label.custom_minimum_size.x = actual_text_width

	# 使用BBCode的[color]标签直接设置文字颜色，这比主题覆盖更可靠
	var text_color_hex: String
	if is_yuki:
		text_color_hex = "#333333"  # 深灰色十六进制
	else:
		text_color_hex = "#333333"  # 深灰色十六进制

	# 拼接BBCode格式的文本：用color标签包裹实际文字内容
	label.text = "[color=" + text_color_hex + "]" + text + "[/color]"

	# ======================================================================
	# 步骤6：组装节点树 - 将子节点按层级关系组合起来
	# ======================================================================

	# Label是气泡的子节点（气泡包裹文字）
	bubble.add_child(label)

	# 气泡是水平容器的子节点（容器管理气泡的位置）
	container.add_child(bubble)

	# ======================================================================
	# 步骤7：设置气泡的对齐方向 - 实现经典聊天布局
	# ======================================================================

	if is_yuki:
		# Yuki的消息靠左对齐
		container.alignment = BoxContainer.ALIGNMENT_BEGIN
	else:
		# 用户的消息靠右对齐
		container.alignment = BoxContainer.ALIGNMENT_END

	# ======================================================================
	# 步骤8：将组装好的气泡容器添加到消息列表并滚动到底部
	# ======================================================================

	# VBoxContainer会自动将这个新容器排列在之前所有消息的下方
	message_list.add_child(container)

	# 自动滚动到最新消息，确保用户始终看到最新内容
	_scroll_to_bottom()

# ============================================================================
# 辅助函数：快速创建一个指定颜色的面板背景样式
# ============================================================================

# 参数color：气泡的背景颜色
# 返回：配置好圆角和内边距的StyleBoxFlat对象
func _create_panel_style(color: Color) -> StyleBoxFlat:
	# 创建扁平样式盒，用于定义面板的外观
	var style = StyleBoxFlat.new()

	# 设置背景填充颜色
	style.bg_color = color

	# 设置四个角的圆角半径为12像素（值越大角越圆）
	style.set_corner_radius_all(12)

	# 设置文字内容与气泡边框的内边距
	# 这些值确保文字不会紧贴气泡边缘，有适当的留白
	style.content_margin_left = 12    # 左侧留白12像素
	style.content_margin_right = 12   # 右侧留白12像素
	style.content_margin_top = 8      # 上方留白8像素
	style.content_margin_bottom = 8   # 下方留白8像素

	return style

# ============================================================================
# 辅助函数：将消息列表滚动到最底部
# ============================================================================
func _scroll_to_bottom():
	# 等待一帧，确保新添加的气泡节点已经完成渲染和布局计算
	# 如果不等这一帧，get_v_scroll_bar().max_value可能还是旧值
	await get_tree().process_frame

	# message_list的父节点是ScrollContainer（MessageScroll）
	# as ScrollContainer进行类型安全转换
	var scroll = message_list.get_parent() as ScrollContainer

	if scroll:
		# 获取垂直滚动条
		var v_scroll = scroll.get_v_scroll_bar()
		# 将滚动位置设置为最大值（即最底部）
		scroll.scroll_vertical = v_scroll.max_value
