# storybook_ui.gd
# 分页故事书 UI — 统一目录版

extends Control

# 页面数据
var pages = []
var current_page_index = 0
var page_template: PackedScene

# 导航映射：标题/日期 → 页码索引
var nav_map = {}  # { "chapter:xxx": page_idx, "interlude:xxx": page_idx, "verse:2024-03-05": page_idx }

# UI 节点
var page_container: VBoxContainer
var current_page: Control
var prev_btn: Button
var next_btn: Button
var toc_btn: Button          # 返回目录按钮
var page_jump_spinbox: SpinBox  # 页码跳转输入框（suffix含总页数）
var sort_btn: Button
var sort_newest_first: bool = true

const CHAPTERS_FILE = "user://story/chapters.json"
const INTERLUDES_FILE = "user://story/interludes.json"
const VERSES_FILE = "user://story/verses.json"

func _ready():
	page_template = load("res://page_template.tscn")
	if not page_template:
		push_error("[Storybook] 无法加载页面模板！")

	var scroll_container = find_child("ScrollContainer", true, false)
	sort_btn = find_child("SortButton", true, false)
	var close_btn = find_child("CloseButton", true, false)
	var bg = find_child("Background", true, false)

	if scroll_container:
		scroll_container.visible = false
	if sort_btn:
		sort_btn.visible = false

	if close_btn:
		close_btn.pressed.connect(_on_close_pressed)
	if bg:
		bg.gui_input.connect(_on_bg_gui_input)
	if sort_btn:
		sort_btn.pressed.connect(_on_sort_pressed)

	# ★ 头部美化：标题样式 + 关闭按钮位置调整
	_beautify_header(close_btn)

	# ★ 背景美化：暖色底 + 星空装饰
	_beautify_background(bg)

	_create_pagination_ui()
	_load_and_paginate()

	if pages.size() > 0:
		_show_page(0, false)
	else:
		print("[Storybook] 没有数据可显示")


# ------------------------------------------------------------
# 头部美化：标题 + 关闭按钮
# ------------------------------------------------------------
func _beautify_header(close_btn: Button):
	"""美化顶部标题栏和关闭按钮位置"""
	# --- 1. 找到并美化标题 ---
	var title_bar = find_child("TitleBar", true, false) as HBoxContainer
	var title_label = find_child("TitleLabel", true, false) as Label

	if title_bar and title_label:
		# 隐藏原始标题文字前缀，改用图片图标
		title_label.text = "我们的故事"
		title_label.add_theme_font_size_override("font_size", 24)
		title_label.add_theme_color_override("font_color", Color(0.5, 0.35, 0.2))

		# --- 在 TitleLabel 前面插入小图标 ---
		var icon_tex_rect = TextureRect.new()
		icon_tex_rect.name = "TitleIcon"
		icon_tex_rect.layout_mode = 2
		icon_tex_rect.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		icon_tex_rect.custom_minimum_size = Vector2(32, 32)
		icon_tex_rect.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		var icon_img = load("res://icon_options/book_icon_48.png") as Texture2D
		if icon_img:
			icon_tex_rect.texture = icon_img

		# 将图标插入到 title_label 前面
		var label_idx = title_label.get_index()
		title_bar.add_child(icon_tex_rect)
		title_bar.move_child(icon_tex_rect, label_idx)

		# 图标与文字间距
		title_bar.add_theme_constant_override("separation", 6)

		# 标题栏居中
		title_bar.alignment = BoxContainer.ALIGNMENT_CENTER

	# --- 2. 关闭按钮移到右上角 ---
	if close_btn:
		close_btn.text = "✕"
		close_btn.flat = true
		close_btn.add_theme_font_size_override("font_size", 18)
		close_btn.add_theme_color_override("font_color", Color(0.6, 0.5, 0.45))
		# 悬停变色效果通过主题实现
		var btn_normal = StyleBoxEmpty.new()
		var btn_hover = StyleBoxFlat.new()
		btn_hover.bg_color = Color(0.9, 0.85, 0.8)
		btn_hover.set_corner_radius_all(10)
		btn_hover.content_margin_left = 6
		btn_hover.content_margin_right = 6
		btn_hover.content_margin_top = 3
		btn_hover.content_margin_bottom = 3
		var btn_pressed = StyleBoxFlat.new()
		btn_pressed.bg_color = Color(0.8, 0.7, 0.65)
		btn_pressed.set_corner_radius_all(10)
		close_btn.add_theme_stylebox_override("normal", btn_normal)
		close_btn.add_theme_stylebox_override("hover", btn_hover)
		close_btn.add_theme_stylebox_override("pressed", btn_pressed)

		# 从 TitleBar 取出，放到 Panel 的绝对定位层
		var panel_node = find_child("Panel", true, false)
		if panel_node:
			var parent = close_btn.get_parent()
			if parent:
				parent.remove_child(close_btn)
			panel_node.add_child(close_btn)

			# 绝对定位：右上角，带边距
			close_btn.set_anchors_preset(Control.PRESET_TOP_RIGHT)
			close_btn.offset_left = -40
			close_btn.offset_top = 8
			close_btn.offset_right = -6
			close_btn.offset_bottom = 36


# ------------------------------------------------------------
# 背景美化：暖色底 + 星空装饰
# ------------------------------------------------------------
func _beautify_background(bg_node: Control):
	"""将主面板背景改为暖色，并添加随机星星装饰层"""
	var panel_node = find_child("Panel", true, false) as Panel
	if not panel_node:
		return

	# --- 1. 面板背景改为暖色 ---
	var panel_style = StyleBoxFlat.new()
	panel_style.bg_color = Color(0.97, 0.94, 0.89)   # 暖米色底
	panel_style.set_corner_radius_all(14)
	panel_style.content_margin_left = 4
	panel_style.content_margin_right = 4
	panel_style.content_margin_top = 2
	panel_style.content_margin_bottom = 4
	panel_node.add_theme_stylebox_override("panel", panel_style)

	# --- 2. 添加星空装饰层（覆盖面板）---
	var star_layer = StarFieldLayer.new()
	star_layer.name = "StarField"
	star_layer.set_anchors_preset(Control.PRESET_FULL_RECT)
	star_layer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	panel_node.add_child(star_layer)


# ============================================================
# 星空装饰层：随机散落的星星图案
# ============================================================
class StarFieldLayer extends Control:
	"""在背景上绘制不规则分布的星星装饰"""

	var stars := []  # [{pos, size, color, rotation}]

	func _ready():
		_generate_stars()

	func _notification(what):
		if what == NOTIFICATION_RESIZED or what == NOTIFICATION_VISIBILITY_CHANGED:
			if visible:
				queue_redraw()

	func _generate_stars():
		"""预生成星星数据（固定种子保证每次一致）"""
		seed(42)  # 固定种子，位置不变
		stars.clear()
		var rect_size = Vector2(1200, 800)  # 参考尺寸，实际绘制时按比例缩放
		for i in range(35):
			var sx = randf() * rect_size.x
			var sy = randf() * rect_size.y
			# 边缘区域密度降低
			if sx < 60 or sx > rect_size.x - 60 or sy < 50 or sy > rect_size.y - 50:
				continue
			# 随机类型：✦ 四角星 / ✧ 小星 / · 圆点 / ☆ 空心星
			var star_type = randi() % 4
			var sz: float
			match star_type:
				0: sz = randf_range(3.5, 7.0)     # 大四角星
				1: sz = randf_range(2.5, 5.5)     # 中星
				2: sz = randf_range(1.0, 3.0)      # 小圆点
				3: sz = randf_range(3.0, 6.0)      # 空心风格
			var alpha = randf_range(0.08, 0.28)    # 很淡，不抢内容焦点
			# 暖金色调
			var sc = Color(
				randf_range(0.75, 0.88),
				randf_range(0.65, 0.78),
				randf_range(0.45, 0.62),
				alpha
			)
			stars.append({
				"rx": sx / rect_size.x,  # 相对X (0~1)
				"ry": sy / rect_size.y,  # 相对Y (0~1)
				"size": sz,
				"color": sc,
				"type": star_type,
				"rotation": randf() * TAU,
			})

	func _draw():
		var rect = get_rect().size
		if rect.x < 20 or rect.y < 20:
			return
		for star in stars:
			var px = star["rx"] * rect.x
			var py = star["ry"] * rect.y
			var pos = Vector2(px, py)
			var sz = star["size"]
			var col = star["color"]
			var t = star["type"]
			match t:
				0:
					_draw_four_point_star(pos, col, sz)
				1:
					_draw_small_star(pos, col, sz)
				2:
					draw_circle(pos, sz, col)
				3:
					_draw_hollow_star(pos, col, sz)

	func _draw_four_point_star(pos: Vector2, col: Color, sz: float):
		"""四角大星"""
		for deg in [45, 135, 225, 315]:
			var rad = deg_to_rad(float(deg))
			draw_line(pos, pos + Vector2(cos(rad), sin(rad)) * sz,
				Color(col.r, col.g, col.b, col.a * 0.6), 1.5, true)
		# 内部十字
		for deg in [0, 90, 180, 270]:
			var rad = deg_to_rad(float(deg))
			draw_line(
				pos + Vector2(cos(rad), sin(rad)) * sz * 0.25,
				pos + Vector2(cos(rad), sin(rad)) * sz * 0.65,
				col, 1.0, true
			)
		draw_circle(pos, sz * 0.18, col)

	func _draw_small_star(pos: Vector2, col: Color, sz: float):
		"""简单小星（六芒风格）"""
		for deg in range(0, 360, 60):
			var rad = deg_to_rad(float(deg))
			var outer = pos + Vector2(cos(rad), sin(rad)) * sz
			if deg % 120 == 0:
				# 长射线
				draw_line(pos, outer, Color(col.r, col.g, col.b, col.a * 0.55), 1.0, true)
			else:
				# 短射线
				draw_line(
					pos + Vector2(cos(rad), sin(rad)) * sz * 0.3,
					outer, Color(col.r, col.g, col.b, col.a * 0.45),
					0.8, true
				)

	func _draw_hollow_star(pos: Vector2, col: Color, sz: float):
		"""空心五角轮廓"""
		var pts = PackedVector2Array()
		for i in range(5):
			var angle_outer = deg_to_rad(float(-90 + i * 72))
			var angle_inner = deg_to_rad(float(-54 + i * 72))
			pts.append(pos + Vector2(cos(angle_outer), sin(angle_outer)) * sz)
			pts.append(pos + Vector2(cos(angle_inner), sin(angle_inner)) * sz * 0.45)
		for i in range(pts.size()):
			var j = (i + 1) % pts.size()
			draw_line(pts[i], pts[j], col, 0.9, true)


# ------------------------------------------------------------
# UI 创建
# ------------------------------------------------------------
func _create_pagination_ui():
	var vbox = find_child("VBoxContainer", true, false)
	if not vbox:
		push_error("[Storybook] 找不到 VBoxContainer！")
		return

	page_container = VBoxContainer.new()
	page_container.name = "PageContainer"
	page_container.layout_mode = 2
	page_container.size_flags_vertical = Control.SIZE_EXPAND_FILL
	page_container.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	vbox.add_child(page_container)

	var nav_bar = HBoxContainer.new()
	nav_bar.name = "NavigationBar"
	nav_bar.size_flags_horizontal = Control.SIZE_FILL
	nav_bar.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	nav_bar.add_theme_constant_override("separation", 8)

	# ★ 导航栏气泡包裹：PanelContainer 提供圆角背景
	var nav_panel = PanelContainer.new()
	nav_panel.name = "NavPanel"
	nav_panel.size_flags_horizontal = Control.SIZE_FILL
	nav_panel.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var nav_style = StyleBoxFlat.new()
	nav_style.bg_color = Color(0.90, 0.86, 0.80)
	nav_style.set_corner_radius_all(12)
	nav_style.content_margin_left = 10
	nav_style.content_margin_right = 10
	nav_style.content_margin_top = 6
	nav_style.content_margin_bottom = 6
	nav_panel.add_theme_stylebox_override("panel", nav_style)
	nav_panel.add_child(nav_bar)

	# 气泡外边距
	var nav_margin = MarginContainer.new()
	nav_margin.name = "NavMargin"
	nav_margin.size_flags_horizontal = Control.SIZE_FILL
	nav_margin.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	nav_margin.add_theme_constant_override("margin_left", 12)
	nav_margin.add_theme_constant_override("margin_right", 12)
	nav_margin.add_theme_constant_override("margin_top", 4)
	nav_margin.add_theme_constant_override("margin_bottom", 6)
	nav_margin.add_child(nav_panel)
	vbox.add_child(nav_margin)

	prev_btn = Button.new()
	prev_btn.name = "PrevButton"
	prev_btn.text = "← 上一页"
	prev_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	prev_btn.pressed.connect(_on_prev_pressed)
	_apply_nav_button_style(prev_btn)
	nav_bar.add_child(prev_btn)

	# 返回目录按钮
	toc_btn = Button.new()
	toc_btn.name = "TocButton"
	toc_btn.text = "📋 目录"
	toc_btn.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	toc_btn.pressed.connect(_on_toc_pressed)
	_apply_nav_button_style(toc_btn)
	nav_bar.add_child(toc_btn)

	# 页码跳转区域：SpinBox（suffix 包含总页数）
	page_jump_spinbox = SpinBox.new()
	page_jump_spinbox.name = "PageJumpSpinBox"
	page_jump_spinbox.min_value = 1
	page_jump_spinbox.max_value = 999
	page_jump_spinbox.value = 1
	page_jump_spinbox.suffix = " / --"
	page_jump_spinbox.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	page_jump_spinbox.custom_minimum_size = Vector2(90, 0)
	page_jump_spinbox.alignment = HORIZONTAL_ALIGNMENT_CENTER
	page_jump_spinbox.value_changed.connect(_on_page_jump_changed)
	nav_bar.add_child(page_jump_spinbox)

	next_btn = Button.new()
	next_btn.name = "NextButton"
	next_btn.text = "下一页 →"
	next_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	next_btn.pressed.connect(_on_next_pressed)
	_apply_nav_button_style(next_btn)
	nav_bar.add_child(next_btn)


func _apply_nav_button_style(btn: Button):
	"""统一美化导航按钮：透明背景 + 文字样式"""
	btn.flat = true
	btn.add_theme_font_size_override("font_size", 16)
	btn.add_theme_color_override("font_color", Color(0.35, 0.25, 0.15))

# ------------------------------------------------------------
# 数据加载与分页（统一目录架构）
# ------------------------------------------------------------
func _load_and_paginate():
	var all_chapters = _load_json_array(CHAPTERS_FILE)
	var all_interludes = _load_json_array(INTERLUDES_FILE)
	var all_verses = _load_json_array(VERSES_FILE)

	pages.clear()
	nav_map.clear()

	# ---- 第一步：全局收集所有行句，按日期分组 ----
	var verse_date_groups = {}
	for v in all_verses:
		var date_str = _extract_date(v.get("created_at", ""))
		if date_str == "":
			date_str = "未知日期"
		if not verse_date_groups.has(date_str):
			verse_date_groups[date_str] = []
		verse_date_groups[date_str].append(v)

	# ---- 第二步：构建目录条目列表 ----
	var toc_entries = {
		"chapters": [],    # [{title, id, entry}]
		"interludes": [],  # [{title, id, entry}]
		"verse_dates": []  # [{date_str, count}]
	}

	# 收集篇章
	for ch in all_chapters:
		ch["type"] = "chapter"
		ch["sort_time"] = ch.get("created_at", "")
		toc_entries["chapters"].append({
			"title": ch.get("title", "未命名章节"),
			"id": ch.get("id", ""),
			"entry": ch
		})

	# 收集扉页
	for il in all_interludes:
		il["type"] = "interlude"
		il["sort_time"] = il.get("created_at", "")
		toc_entries["interludes"].append({
			"title": il.get("title", "未命名扉页"),
			"id": il.get("id", ""),
			"entry": il
		})

	# 收集行句日期
	for date_str in verse_date_groups.keys():
		toc_entries["verse_dates"].append({
			"date_str": date_str,
			"count": verse_date_groups[date_str].size()
		})

	# ---- 第三步：确定排序 ----
	if sort_newest_first:
		toc_entries["chapters"].sort_custom(func(a, b):
			return str(a.entry.get("sort_time", "")) > str(b.entry.get("sort_time", ""))
		)
		toc_entries["interludes"].sort_custom(func(a, b):
			return str(a.entry.get("sort_time", "")) > str(b.entry.get("sort_time", ""))
		)
	else:
		toc_entries["chapters"].sort_custom(func(a, b):
			return str(a.entry.get("sort_time", "")) < str(b.entry.get("sort_time", ""))
		)
		toc_entries["interludes"].sort_custom(func(a, b):
			return str(a.entry.get("sort_time", "")) < str(b.entry.get("sort_time", ""))
		)

	# 行句日期始终按最新优先显示在目录中
	var sorted_verse_dates = toc_entries["verse_dates"]
	sorted_verse_dates.sort_custom(func(a, b):
		return a.date_str > b.date_str
	)
	toc_entries["verse_dates"] = sorted_verse_dates

	# ---- 第四步：构建页面数组 ----
	# 页面 0 = 目录页
	var toc_page_entry = {
		"type": "toc",
		"chapters": toc_entries["chapters"],
		"interludes": toc_entries["interludes"],
		"verse_dates": toc_entries["verse_dates"],
		"verse_date_groups": verse_date_groups
	}
	pages.append([toc_page_entry])

	# 后续页面 = 内容页（按目录顺序排列）
	# 先添加所有篇章
	for ch_info in toc_entries["chapters"]:
		nav_map["chapter:" + ch_info.title] = pages.size()
		pages.append([ch_info.entry])

	# 再添加所有扉页
	for il_info in toc_entries["interludes"]:
		nav_map["interlude:" + il_info.title] = pages.size()
		pages.append([il_info.entry])

	# 最后添加行句详情页（按日期排序）
	var detail_sorted_dates = verse_date_groups.keys()
	detail_sorted_dates.sort()
	if sort_newest_first:
		detail_sorted_dates.reverse()

	for date_str in detail_sorted_dates:
		var verses = verse_date_groups[date_str]
		# 详情内按时间正序排列
		verses.sort_custom(func(a, b):
			return str(a.get("created_at", "")) < str(b.get("created_at", ""))
		)
		var detail_entry = {
			"type": "verse_detail",
			"date": date_str,
			"verses": verses
		}
		nav_map["verse:" + date_str] = pages.size()
		pages.append([detail_entry])

	print("[Storybook] 分页完成，共 ", pages.size(), " 页（含1个目录页）")

func _extract_date(time_val) -> String:
	"""从 created_at 中提取日期字符串，兼容多种格式"""
	var s = str(time_val).strip_edges()
	if s == "":
		return ""
	# 尝试标准格式 YYYY-MM-DD ...
	if s.contains("-") and s.length() >= 10:
		return s.substr(0, 10)
	# 尝试格式 YYYY/MM/DD
	if s.contains("/") and s.length() >= 10:
		var parts = s.split("/")
		if parts.size() >= 3:
			return parts[0] + "-" + parts[1].pad_zeros(2) + "-" + parts[2].pad_zeros(2)
	# 无法解析，返回原值作为兜底显示
	return s

# ------------------------------------------------------------
# 页面创建（使用场景模板）
# ------------------------------------------------------------
func _create_page_ui(page_index: int) -> Control:
	var entries = pages[page_index]
	if entries.size() == 0:
		return null

	var first_entry = entries[0]
	var entry_type = first_entry.get("type", "verse")

	print("[Storybook] 创建页面 ", page_index, "，类型：", entry_type)

	if not page_template:
		push_error("[Storybook] 页面模板未加载！")
		return null

	var page = page_template.instantiate()
	page.name = "Page_" + str(page_index)
	page.layout_mode = 2
	page.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	page.size_flags_vertical = Control.SIZE_EXPAND_FILL

	var title_label = page.get_node("VBox/TitleLabel") as Label
	var content_vbox = page.get_node("VBox/ContentScroll/ContentVBox") as VBoxContainer
	var time_label = page.get_node("VBox/TimeLabel") as Label

	match entry_type:
		"toc":
			_create_toc_ui(first_entry, title_label, content_vbox, time_label)

		"chapter":
			title_label.text = "📖  " + first_entry.get("title", "未命名章节")
			title_label.add_theme_color_override("font_color", Color(0.65, 0.45, 0.15))
			_create_content_text(content_vbox, first_entry.get("content", ""), Color(0.3, 0.25, 0.18), 20, "chapter")
			time_label.text = "✍  " + first_entry.get("time_sense", first_entry.get("created_at", ""))
			time_label.visible = true

		"interlude":
			title_label.text = "📔  " + first_entry.get("title", "未命名扉页")
			title_label.add_theme_color_override("font_color", Color(0.2, 0.35, 0.65))
			_create_content_text(content_vbox, first_entry.get("content", ""), Color(0.25, 0.28, 0.35), 20, "interlude")
			time_label.text = "✍  " + first_entry.get("time_sense", first_entry.get("created_at", ""))
			time_label.visible = true

		"verse_detail":
			title_label.text = "✦  " + _format_date_display(first_entry.get("date", ""))
			title_label.add_theme_color_override("font_color", Color(0.45, 0.45, 0.45))
			time_label.visible = false

			var verses = first_entry.get("verses", [])
			for verse in verses:
				_create_verse_bubble(content_vbox, verse)

		_:
			pass

	# ★ 为页面 PanelContainer 添加圆角背景样式
	var page_bg_style = StyleBoxFlat.new()
	page_bg_style.bg_color = Color(1.0, 0.98, 0.95)
	page_bg_style.set_corner_radius_all(14)
	page_bg_style.content_margin_left = 8
	page_bg_style.content_margin_right = 8
	page_bg_style.content_margin_top = 8
	page_bg_style.content_margin_bottom = 8
	page.add_theme_stylebox_override("panel", page_bg_style)

	return page


# === 目录页 UI ===
func _create_toc_ui(toc_data: Dictionary, title_label: Label, content_vbox: VBoxContainer, time_label: Label):
	title_label.text = "📋  目录"
	title_label.add_theme_color_override("font_color", Color(0.3, 0.3, 0.3))
	time_label.visible = false

	var chapters = toc_data.get("chapters", [])
	var interludes = toc_data.get("interludes", [])
	var verse_dates = toc_data.get("verse_dates", [])

	# --- 篇章区域 ---
	if chapters.size() > 0:
		_create_toc_section(content_vbox, "📖  篇章", chapters.size())
		for i in range(chapters.size()):
			var ch = chapters[i]
			var btn_text = "  %d.  %s" % [i + 1, ch.title]
			_create_toc_item(content_vbox, btn_text, "_on_toc_chapter_pressed", ch.title, Color(0.65, 0.45, 0.15), "chapter")

	# --- 扉页区域 ---
	if interludes.size() > 0:
		_create_toc_section(content_vbox, "📔  扉页", interludes.size())
		for i in range(interludes.size()):
			var il = interludes[i]
			var btn_text = "  %d.  %s" % [i + 1, il.title]
			_create_toc_item(content_vbox, btn_text, "_on_toc_interlude_pressed", il.title, Color(0.2, 0.35, 0.65), "interlude")

	# --- 行句区域 ---
	if verse_dates.size() > 0:
		# 计算总条数
		var total_count = 0
		for vd in verse_dates:
			total_count += vd.count
		_create_toc_section(content_vbox, "✦  行句记录", total_count)
		for vd in verse_dates:
			var display_date = _format_date_display(vd.date_str)
			var btn_text = "📅  %s  →  共 %d 条" % [display_date, vd.count]
			_create_toc_item(content_vbox, btn_text, "_on_toc_verse_pressed", vd.date_str, Color(0.45, 0.45, 0.45), "verse")


func _create_toc_section(parent: VBoxContainer, title: String, count: int):
	"""创建目录分区标题"""
	var section_label = RichTextLabel.new()
	section_label.bbcode_enabled = true
	section_label.text = "\n[b][color=#444444]%s  (%d)[/color][/b]\n" % [title, count]
	section_label.fit_content = true
	section_label.scroll_active = false
	section_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	section_label.custom_minimum_size = Vector2(100, 30)
	section_label.add_theme_font_size_override("font_size", 18)

	var sec_margin = MarginContainer.new()
	sec_margin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sec_margin.add_theme_constant_override("margin_left", 30)
	sec_margin.add_theme_constant_override("margin_right", 30)
	sec_margin.add_theme_constant_override("margin_top", 8)
	sec_margin.add_child(section_label)
	parent.add_child(sec_margin)


func _create_toc_item(parent: VBoxContainer, btn_text: String, signal_method: String, bind_value: String, item_color: Color, tier: String = "verse"):
	"""创建可点击的目录项（按等级不同气泡样式）"""
	var btn = Button.new()
	btn.text = btn_text
	btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	btn.alignment = HORIZONTAL_ALIGNMENT_LEFT
	btn.add_theme_color_override("font_color", item_color)
	btn.pressed.connect(Callable(self, signal_method).bind(bind_value))

	# ★ 按等级设置不同的气泡背景 + 更突出的颜色
	var bg_color: Color
	var corner_r: int
	var font_sz: int
	match tier:
		"chapter":
			bg_color = Color(1.0, 0.94, 0.82)   # 深金琥珀底
			corner_r = 10
			font_sz = 19
		"interlude":
			bg_color = Color(0.88, 0.90, 0.98)   # 淡蓝紫底
			corner_r = 8
			font_sz = 18
		_:
			bg_color = Color(0.94, 0.93, 0.90)   # 浅灰暖底
			corner_r = 6
			font_sz = 17

	btn.add_theme_font_size_override("font_size", font_sz)

	# ★ flat 必须为 false，否则不绘制 stylebox 背景气泡
	btn.flat = false

	var normal_s = StyleBoxFlat.new()
	normal_s.bg_color = bg_color
	normal_s.set_corner_radius_all(corner_r)
	normal_s.content_margin_left = 16
	normal_s.content_margin_right = 16
	normal_s.content_margin_top = 8
	normal_s.content_margin_bottom = 8

	var hover_s = StyleBoxFlat.new()
	hover_s.bg_color = bg_color.lightened(0.06)
	hover_s.set_corner_radius_all(corner_r)
	hover_s.content_margin_left = 16
	hover_s.content_margin_right = 16
	hover_s.content_margin_top = 8
	hover_s.content_margin_bottom = 8

	btn.add_theme_stylebox_override("normal", normal_s)
	btn.add_theme_stylebox_override("hover", hover_s)

	var btn_m = MarginContainer.new()
	btn_m.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	btn_m.add_theme_constant_override("margin_left", 40)
	btn_m.add_theme_constant_override("margin_right", 30)
	btn_m.add_theme_constant_override("margin_top", 2)
	btn_m.add_theme_constant_override("margin_bottom", 2)
	btn_m.add_child(btn)
	parent.add_child(btn_m)


# === 正文内容创建（三级装饰气泡）===
func _create_content_text(parent: VBoxContainer, raw_content: String, text_color: Color,
						   font_size: int, tier: String = "verse"):
	"""
	创建带首行缩进的装饰性内容卡片
	tier: "chapter"(最华丽) / "interlude"(优雅) / "verse"(简洁)
	"""
	# 外层边距
	var outer_margin = MarginContainer.new()
	outer_margin.size_flags_horizontal = Control.SIZE_EXPAND_FILL

	match tier:
		"chapter":
			outer_margin.add_theme_constant_override("margin_left", 22)
			outer_margin.add_theme_constant_override("margin_right", 22)
			outer_margin.add_theme_constant_override("margin_top", 12)
			outer_margin.add_theme_constant_override("margin_bottom", 10)
		"interlude":
			outer_margin.add_theme_constant_override("margin_left", 24)
			outer_margin.add_theme_constant_override("margin_right", 24)
			outer_margin.add_theme_constant_override("margin_top", 11)
			outer_margin.add_theme_constant_override("margin_bottom", 9)
		_:
			outer_margin.add_theme_constant_override("margin_left", 25)
			outer_margin.add_theme_constant_override("margin_right", 25)
			outer_margin.add_theme_constant_override("margin_top", 10)
			outer_margin.add_theme_constant_override("margin_bottom", 8)

	parent.add_child(outer_margin)

	# === 底层：内容容器（按等级不同底色和内边距）===
	var content_container = PanelContainer.new()
	content_container.name = "ContentPanel"
	content_container.size_flags_horizontal = Control.SIZE_EXPAND_FILL

	var bg_style = StyleBoxFlat.new()
	var cr: int
	match tier:
		"chapter":  # 篇章：金琥珀调，大圆角，宽松内边距
			bg_style.bg_color = Color(1.0, 0.97, 0.90)    # 暖金色底
			cr = 16
			bg_style.content_margin_left = 24
			bg_style.content_margin_right = 20
			bg_style.content_margin_top = 14
			bg_style.content_margin_bottom = 14
		"interlude":  # 扉页：淡蓝紫调，中等圆角
			bg_style.bg_color = Color(0.95, 0.96, 1.0)     # 淡蓝紫底
			cr = 15
			bg_style.content_margin_left = 22
			bg_style.content_margin_right = 18
			bg_style.content_margin_top = 12
			bg_style.content_margin_bottom = 12
		_:          # 行句/默认：暖杏色
			bg_style.bg_color = Color(0.99, 0.97, 0.93)
			cr = 14
			bg_style.content_margin_left = 20
			bg_style.content_margin_right = 18
			bg_style.content_margin_top = 12
			bg_style.content_margin_bottom = 12

	bg_style.set_corner_radius_all(cr)
	content_container.add_theme_stylebox_override("panel", bg_style)

	# 正文文本
	var label = RichTextLabel.new()
	label.bbcode_enabled = true
	label.text = "\n[color=%s]　　%s[/color]\n" % [text_color.to_html(), raw_content.replace("\n", "\n　　")]
	label.fit_content = true
	label.scroll_active = false
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	label.custom_minimum_size = Vector2(100, 50)
	label.add_theme_font_size_override("font_size", font_size)
	content_container.add_child(label)

	outer_margin.add_child(content_container)

	# === 顶层：按等级选择不同的装饰绘制层 ===
	var deco_layer: Control
	match tier:
		"chapter":
			deco_layer = ChapterDecoLayer.new(cr)
		"interlude":
			deco_layer = InterludeDecoLayer.new(cr)
		_:
			deco_layer = VerseDecoLayer.new(cr)

	deco_layer.name = tier + "_Deco"
	deco_layer.layout_mode = 1
	deco_layer.set_anchors_preset(Control.PRESET_FULL_RECT)
	deco_layer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	outer_margin.add_child(deco_layer)
	outer_margin.move_child(deco_layer, outer_margin.get_child_count() - 1)


# ============================================================
# 三级装饰绘制层 —— 篇章（最华丽·金琥珀）
# ============================================================
class ChapterDecoLayer extends Control:
	var border_outer := Color(0.75, 0.60, 0.35)
	var border_inner := Color(0.88, 0.78, 0.55)
	var star_color := Color(0.85, 0.70, 0.35)
	var accent_color := Color(0.78, 0.65, 0.38)
	var _cr: float
	var _is_ready := false

	func _init(corner_r: float): _cr = corner_r
	func _ready(): _is_ready = true
	func _notification(what):
		if what in [NOTIFICATION_RESIZED, NOTIFICATION_VISIBILITY_CHANGED]:
			if visible and _is_ready: queue_redraw()

	func _draw():
		var rect = get_rect().size; if rect.x < 4 or rect.y < 4: return
		var cr = _cr
		# 双层描边
		for w_idx in range(2):
			var sb = StyleBoxFlat.new(); sb.bg_color = Color(0,0,0,0)
			sb.border_width_left = (3 - w_idx); sb.border_width_top = (3 - w_idx)
			sb.border_width_right = (3 - w_idx); sb.border_width_bottom = (3 - w_idx)
			sb.border_color = border_outer if w_idx == 0 else border_inner
			sb.set_corner_radius_all(cr); draw_style_box(sb, Rect2(Vector2.ZERO, rect))

		# 左上大四角星+环绕小点
		var sp = Vector2(cr + 8, 11)
		for d in [45,135,225,315]:
			var r = deg_to_rad(float(d))
			draw_line(sp, sp+Vector2(cos(r),sin(r))*5.5, Color(star_color.r,star_color.g,star_color.b,0.55), 2.0, true)
			draw_line(sp+Vector2(cos(r),sin(r))*5.5*0.3, sp+Vector2(cos(r),sin(r))*5.5*0.72,
				Color(star_color.r,star_color.g,star_color.b,0.45), 1.2, true)
		for d in [160,200,240,280]:
			var r = deg_to_rad(float(d))
			draw_circle(sp+Vector2(cos(r),sin(r))*9, 1.6, Color(star_color.r,star_color.g,star_color.b,0.25))
		draw_circle(sp, 1.1, star_color)

		# 右上小星
		var sp2 = Vector2(rect.x-cr-10, 13)
		for d in [45,135,225,315]:
			var r = deg_to_rad(float(d))
			draw_line(sp2, sp2+Vector2(cos(r),sin(r))*3.2, Color(star_color.r,star_color.g,star_color.b,0.4), 1.3, true)
		draw_circle(sp2, 1.15, Color(star_color.r,star_color.g,star_color.b,0.7))

		# 右下大圆点
		draw_circle(Vector2(rect.x-cr-9, rect.y-13), 3.0, Color(accent_color.r,accent_color.g,accent_color.b,0.32))

		# 双波浪线
		_draw_waves(rect, cr, accent_color, 0.28, 8, 14)
		_draw_waves(rect, cr, accent_color, 0.14, 18, 20)

	func _draw_waves(sz:Vector2, cr_f:float, col:Color, a:float, yo:int, sp:int):
		var wy = sz.y - yo; var ws = cr_f + 24; var we = sz.x - cr_f - 20
		if we > ws + 30:
			var lc = Color(col.r,col.g,col.b,a)
			for x in range(int(ws),int(we),sp):
				draw_arc(Vector2(x+sp/2.0,wy), 6.0, PI*0.82,PI*1.18,6,lc,1.2,true)


# ============================================================
# 三级装饰绘制层 —— 扉页（优雅·淡蓝紫）
# ============================================================
class InterludeDecoLayer extends Control:
	var border_color := Color(0.58, 0.55, 0.75)
	var star_color := Color(0.55, 0.52, 0.78)
	var accent_color := Color(0.60, 0.57, 0.76)
	var _cr: float; var _is_ready := false

	func _init(corner_r: float): _cr = corner_r
	func _ready(): _is_ready = true
	func _notification(what):
		if what in [NOTIFICATION_RESIZED, NOTIFICATION_VISIBILITY_CHANGED]:
			if visible and _is_ready: queue_redraw()

	func _draw():
		var rect = get_rect().size; if rect.x < 4 or rect.y < 4: return
		var cr = _cr
		var sb = StyleBoxFlat.new(); sb.bg_color=Color(0,0,0,0)
		sb.border_width_left=1;sb.border_width_top=1;sb.border_width_right=1;sb.border_width_bottom=1
		sb.border_color=border_color;sb.set_corner_radius_all(cr)
		draw_style_box(sb, Rect2(Vector2.ZERO,rect))

		# 月牙装饰
		var mp = Vector2(cr+7, 10)
		draw_arc(mp+Vector2(-2,0), 5.0, -PI*0.6, PI*0.6, 10, star_color, 1.5, true)
		draw_arc(mp+Vector2(1.5,-1), 4.0, PI*0.4, PI*1.6, 8,
			Color(star_color.r,star_color.g,star_color.b,0.5), 1.2, true)

		# 右上十字星
		var cp = Vector2(rect.x-cr-9, 12)
		for d in [45,135,225,315]:
			var r = deg_to_rad(float(d))
			draw_line(cp, cp+Vector2(cos(r),sin(r))*3.2, Color(star_color.r,star_color.g,star_color.b,0.38),1.1,true)
		draw_circle(cp, 1.2, Color(star_color.r,star_color.g,star_color.b,0.5))

		# 右下菱形
		var dp = Vector2(rect.x-cr-8, rect.y-11)
		for i in 4:
			var a = deg_to_rad(90.0*i)
			draw_line(dp, dp+Vector2(cos(a),sin(a))*3.5, Color(accent_color.r,accent_color.g,accent_color.b,0.26),1.0,true)
		draw_circle(dp, 1.0, Color(accent_color.r,accent_color.g,accent_color.b,0.3))

		# 波浪线
		var wy = rect.y-6; var ws=cr+20; var we=rect.x-cr-16
		if we > ws+24:
			for x in range(int(ws),int(we),14):
				draw_arc(Vector2(x+7,wy), 5.0, PI*0.86,PI*1.14,5,
					Color(accent_color.r,accent_color.g,accent_color.b,0.17),1.0,true)


# ============================================================
# 三级装饰绘制层 —— 行句（简洁·暖杏）
# ============================================================
class VerseDecoLayer extends Control:
	var border_color := Color(0.80, 0.70, 0.55)
	var star_color := Color(0.82, 0.72, 0.57)
	var _cr: float; var _is_ready := false

	func _init(corner_r: float): _cr = corner_r
	func _ready(): _is_ready = true
	func _notification(what):
		if what in [NOTIFICATION_RESIZED, NOTIFICATION_VISIBILITY_CHANGED]:
			if visible and _is_ready: queue_redraw()

	func _draw():
		var rect = get_rect().size; if rect.x < 4 or rect.y < 4: return
		var cr = _cr
		var sb = StyleBoxFlat.new(); sb.bg_color=Color(0,0,0,0)
		sb.border_width_left=1;sb.border_width_top=1;sb.border_width_right=1;sb.border_width_bottom=1
		sb.border_color=border_color;sb.set_corner_radius_all(cr)
		draw_style_box(sb, Rect2(Vector2.ZERO,rect))

		var pos = Vector2(cr+6, 9)
		for d in [45,135,225,315]:
			var r = deg_to_rad(float(d))
			draw_line(pos, pos+Vector2(cos(r),sin(r))*4.0, Color(star_color.r,star_color.g,star_color.b,0.4),1.3,true)
			draw_line(pos+Vector2(cos(r),sin(r))*1.4, pos+Vector2(cos(r),sin(r))*4.0, star_color,1.0,true)
		draw_circle(pos, 1.5, star_color)

		draw_circle(Vector2(rect.x-cr-7, rect.y-11), 2.3,
			Color(border_color.r,border_color.g,border_color.b,0.28))

		var ly = rect.y-6; var ls=cr+22; var le=rect.x-cr-18
		if le > ls+30:
			var lc = Color(border_color.r,border_color.g,border_color.b,0.18)
			for x in range(int(ls),int(le),16):
				draw_arc(Vector2(x+8,ly), 5.5, PI*0.85,PI*1.15,5,lc,1.0,true)


# === 行句气泡卡片（双层架构：容器+装饰层）===
func _create_verse_bubble(parent: VBoxContainer, verse_data: Dictionary):
	"""创建一条行句的装饰性气泡卡片"""
	# 外层边距
	var outer_margin = MarginContainer.new()
	outer_margin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	outer_margin.add_theme_constant_override("margin_left", 25)
	outer_margin.add_theme_constant_override("margin_right", 25)
	outer_margin.add_theme_constant_override("margin_top", 8)
	outer_margin.add_theme_constant_override("margin_bottom", 8)
	parent.add_child(outer_margin)

	# === 底层：内容容器（带渐变背景）===
	var content_container = PanelContainer.new()
	content_container.name = "BubbleContent"
	content_container.size_flags_horizontal = Control.SIZE_EXPAND_FILL

	# 渐变背景样式（StyleBoxFlat 原生支持 bg_color）
	var bg_style = StyleBoxFlat.new()
	bg_style.bg_color = Color(0.99, 0.96, 0.92)        # 暖白杏色底
	bg_style.set_corner_radius_all(14)
	bg_style.content_margin_left = 16
	bg_style.content_margin_right = 14
	bg_style.content_margin_top = 10
	bg_style.content_margin_bottom = 10
	content_container.add_theme_stylebox_override("panel", bg_style)

	# 内容 VBox
	var inner_vbox = VBoxContainer.new()
	inner_vbox.name = "BubbleInner"
	inner_vbox.layout_mode = 2
	inner_vbox.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	content_container.add_child(inner_vbox)

	# 时间标签
	var time_text = _extract_time_part(verse_data.get("created_at", ""))
	if time_text != "":
		var time_lbl = Label.new()
		time_lbl.text = "🕐 " + time_text
		time_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
		time_lbl.add_theme_font_size_override("font_size", 13)
		time_lbl.add_theme_color_override("font_color", Color(0.7, 0.6, 0.5))
		time_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		inner_vbox.add_child(time_lbl)

	# 正文内容
	var vl = RichTextLabel.new()
	vl.bbcode_enabled = true
	vl.text = "[color=#444444]" + verse_data.get("content", "") + "[/color]"
	vl.fit_content = true
	vl.scroll_active = false
	vl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	vl.custom_minimum_size = Vector2(80, 28)
	vl.add_theme_font_size_override("font_size", 17)
	inner_vbox.add_child(vl)

	outer_margin.add_child(content_container)

	# === 顶层：装饰绘制层（覆盖在容器上方）===
	var deco_layer = BubbleDecoLayer.new()
	deco_layer.name = "BubbleDeco"
	deco_layer.layout_mode = 1  # 使用锚点定位
	deco_layer.set_anchors_preset(Control.PRESET_FULL_RECT)  # 填满父级
	deco_layer.mouse_filter = Control.MOUSE_FILTER_IGNORE  # 不阻挡鼠标事件
	outer_margin.add_child(deco_layer)
	# 把装饰层移到内容之上
	outer_margin.move_child(deco_layer, outer_margin.get_child_count() - 1)


# ============================================================
# 气泡装饰绘制层（独立 Control 节点）
# ============================================================
class BubbleDecoLayer extends Control:
	"""覆盖在气泡上方的纯绘制节点——渐变+花纹+边框"""

	var grad_top := Color(1.0, 1.0, 0.97)
	var grad_bottom := Color(0.97, 0.93, 0.87)
	var border_color := Color(0.80, 0.70, 0.55)
	var corner_radius := 14
	var star_color := Color(0.82, 0.72, 0.57)
	var _is_ready := false

	func _ready():
		_is_ready = true
		clip_contents = true  # 圆角裁剪

	func _notification(what):
		if what == NOTIFICATION_RESIZED or what == NOTIFICATION_VISIBILITY_CHANGED:
			if visible and _is_ready:
				queue_redraw()

	func _draw():
		var rect = get_rect().size
		if rect.x < 4 or rect.y < 4:
			return

		var cr = corner_radius
		# 只画装饰：边框 + 星 + 圆点 + 波浪（不填底色，底色由内容容器负责）
		_draw_rounded_border(rect, cr)
		_draw_corner_star(cr)
		_draw_bottom_dot(rect, cr)
		_draw_wave_line(rect, cr)

	func _draw_gradient_fill(size: Vector2, cr: float):
		"""垂直渐变填充（圆角矩形）"""
		var steps = min(int(size.y), 180)
		for i in range(steps):
			var t = float(i) / max(float(steps - 1), 1.0)
			var col = grad_top.lerp(grad_bottom, t)
			var y = float(i)
			var left := 0.0
			var right := size.x
			# 上圆角裁剪
			if y < cr:
				var dy = cr - y
				var offset = sqrt(max(cr * cr - dy * dy, 0))
				left = cr - offset
				right = size.x - left
			# 下圆角裁剪
			elif y > size.y - cr:
				var dy = y - (size.y - cr)
				var offset = sqrt(max(cr * cr - dy * dy, 0))
				left = cr - offset
				right = size.x - left
			draw_line(Vector2(left, y), Vector2(right, y), col, 1, true)

	func _draw_rounded_border(size: Vector2, cr: float):
		"""圆角描边"""
		var sb = StyleBoxFlat.new()
		sb.bg_color = Color(0, 0, 0, 0)
		sb.border_width_left = 1
		sb.border_width_top = 1
		sb.border_width_right = 1
		sb.border_width_bottom = 1
		sb.border_color = border_color
		sb.set_corner_radius_all(cr)
		draw_style_box(sb, Rect2(Vector2.ZERO, size))

	func _draw_corner_star(cr: float):
		"""左上角四角星装饰"""
		var pos = Vector2(cr + 5, 7)
		var sz = 3.5
		for deg in [45, 135, 225, 315]:
			var rad = deg_to_rad(float(deg))
			draw_line(pos, pos + Vector2(cos(rad), sin(rad)) * sz,
				Color(star_color.r, star_color.g, star_color.b, 0.45), 1.2, true)
			var inner_pos = pos + Vector2(cos(rad), sin(rad)) * (sz * 0.35)
			draw_line(inner_pos, pos + Vector2(cos(rad), sin(rad)) * sz,
				star_color, 1.0, true)
		draw_circle(pos, 1.4, star_color)

	func _draw_bottom_dot(size: Vector2, cr: float):
		"""右下角小圆点"""
		draw_circle(Vector2(size.x - cr - 6, size.y - 9), 2.0,
			Color(border_color.r, border_color.g, border_color.b, 0.3))

	func _draw_wave_line(size: Vector2, cr: float):
		"""底部微波浪装饰线"""
		var wy = size.y - 5
		var wx_start = cr + 18
		var wx_end = size.x - cr - 14
		if wx_end > wx_start + 24:
			var wc = Color(border_color.r, border_color.g, border_color.b, 0.22)
			for x in range(int(wx_start), int(wx_end), 10):
				draw_arc(Vector2(x + 5, wy), 4.5, PI * 0.88, PI * 1.12, 6, wc, 1.0, true)


func _extract_time_part(full_time: String) -> String:
	"""从完整 created_at 中提取时间部分 (HH:MM 或描述性时段)"""
	var s = str(full_time).strip_edges()
	if s == "":
		return ""
	# 标准日期时间格式 "YYYY-MM-DD HH:MM:SS" → 提取时间部分
	if s.contains(" ") and s.length() >= 16:
		var parts = s.split(" ")
		if parts.size() >= 2:
			var time_part = parts[1]
			if time_part.contains(":"):
				var t_parts = time_part.split(":")
				return t_parts[0] + ":" + t_parts[1]
	# 如果包含中文且不是纯日期，返回原文作为描述
	if _contains_chinese(s):
		return s
	return ""


# ------------------------------------------------------------
# 日期格式化
# ------------------------------------------------------------
func _format_date_display(date_str: String) -> String:
	"""将日期字符串转为友好显示格式，只保留日期部分"""
	if date_str == "" or date_str == "未知日期":
		return date_str if date_str != "" else "未知日期"

	# 标准 YYYY-MM-DD 格式
	if date_str.count("-") >= 2 and date_str.length() >= 10:
		var parts = date_str.split("-")
		if parts.size() >= 3:
			var month = int(parts[1])
			var day = int(parts[2])
			return str(month) + "月" + str(day) + "日"

	# 包含中文的描述性文本（如"与Yuki相识的第1年 3月5日 傍晚 句末"）
	# 策略：尝试提取 "X月X日" 模式，过滤掉时段词和前后缀
	if _contains_chinese(date_str):
		return _extract_clean_date(date_str)

	return date_str


func _extract_clean_date(s: String) -> String:
	"""从中文描述性文本中删除时段词，保留年月日等核心信息"""
	# 只删除时段相关词汇，保留年/月/日/旬等
	var time_keywords = ["凌晨", "早上", "上午", "中午", "下午", "傍晚", "晚上", "深夜", "夜晚", "午夜",
						 "清晨", "黄昏", "句初", "句中", "句末"]
	var cleaned = s
	for kw in time_keywords:
		cleaned = cleaned.replace(kw, "")
	# 清理多余空格（连续空格→单空格，首尾去空）
	cleaned = cleaned.replace("  ", " ").strip_edges()
	return cleaned if cleaned != "" else s


func _contains_chinese(s: String) -> bool:
	for c in s:
		if c >= '一' and c <= '龥':
			return true
	return false


# ------------------------------------------------------------
# 目录点击事件
# ------------------------------------------------------------
func _on_toc_chapter_pressed(title: String):
	var key = "chapter:" + title
	if nav_map.has(key):
		_show_page(nav_map[key], true)
		print("[Storybook] 目录跳转 → 篇章「%s」第%d页" % [title, nav_map[key]])

func _on_toc_interlude_pressed(title: String):
	var key = "interlude:" + title
	if nav_map.has(key):
		_show_page(nav_map[key], true)
		print("[Storybook] 目录跳转 → 扉页「%s」第%d页" % [title, nav_map[key]])

func _on_toc_verse_pressed(date_str: String):
	var key = "verse:" + date_str
	if nav_map.has(key):
		_show_page(nav_map[key], true)
		print("[Storybook] 目录跳转 → 行句 %s 第%d页" % [date_str, nav_map[key]])

# ------------------------------------------------------------
# 页面显示与导航
# ------------------------------------------------------------
func _show_page(page_index: int, use_animation: bool = true):
	if page_index < 0 or page_index >= pages.size():
		return

	if current_page and is_instance_valid(current_page):
		page_container.remove_child(current_page)
		current_page.queue_free()
		current_page = null

	await get_tree().process_frame

	var new_page = _create_page_ui(page_index)
	if not new_page:
		return

	new_page.visible = false
	page_container.add_child(new_page)

	await get_tree().process_frame

	new_page.visible = true
	current_page = new_page
	current_page_index = page_index

	_update_navigation()

func _update_navigation():
	var total = pages.size()
	var current = current_page_index + 1

	# 更新页码跳转控件（suffix 包含总页数）
	if page_jump_spinbox:
		page_jump_spinbox.max_value = max(1, total)
		page_jump_spinbox.value = current
		page_jump_spinbox.suffix = " / " + str(total)

	# 更新按钮状态
	if prev_btn:
		prev_btn.disabled = (current_page_index == 0)
	if next_btn:
		next_btn.disabled = (current_page_index >= pages.size() - 1)
	# 目录按钮：在目录页时禁用
	if toc_btn:
		toc_btn.disabled = (current_page_index == 0)

func _on_prev_pressed():
	if current_page_index > 0:
		_show_page(current_page_index - 1, true)

func _on_next_pressed():
	if current_page_index < pages.size() - 1:
		_show_page(current_page_index + 1, true)

func _on_toc_pressed():
	"""返回目录页"""
	if pages.size() > 0 and current_page_index != 0:
		_show_page(0, true)

func _on_page_jump_changed(value: float):
	"""SpinBox 值变化时跳转到指定页"""
	var target = int(value) - 1  # SpinBox 从 1 开始，内部从 0 开始
	if target >= 0 and target < pages.size() and target != current_page_index:
		_show_page(target, true)

func _on_sort_pressed():
	sort_newest_first = not sort_newest_first
	if sort_btn:
		sort_btn.text = "↓ 最新在前" if sort_newest_first else "↑ 最早在前"
	_load_and_paginate()
	if pages.size() > 0:
		current_page_index = 0
		_show_page(0, false)

# ------------------------------------------------------------
# 关闭
# ------------------------------------------------------------
func _on_close_pressed():
	queue_free()

func _on_bg_gui_input(event: InputEvent):
	if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		queue_free()

# ------------------------------------------------------------
# 数据加载工具
# ------------------------------------------------------------
func _load_json_array(file_path: String) -> Array:
	if FileAccess.file_exists(file_path):
		var file = FileAccess.open(file_path, FileAccess.READ)
		var content = file.get_as_text()
		file.close()
		var json = JSON.new()
		if json.parse(content) == OK and json.data is Array:
			return json.data
	return []
