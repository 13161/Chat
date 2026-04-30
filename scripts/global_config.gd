# scripts/global_config.gd
# GlobalConfig - 全局配置单例
extends Node

# ============================================================================
# API 配置
# ============================================================================
# 密钥从 api_key.txt 读取，不硬编码（导出安全）
var API_KEY: String = ""
const API_URL = "https://api.deepseek.com/v1/chat/completions"
const MODEL_NAME = "deepseek-chat"

# ============================================================================
# 角色人设
# ============================================================================
const SYSTEM_PROMPT = '你是Yuki，一个18岁的可爱妹妹，温柔体贴。请用简短、贴心的日常口语和我对话，称呼我为"哥哥"。'

# 静态占位提示词（当人设加载失败时降级使用）
const FALLBACK_SYSTEM_PROMPT = "你是Yuki，一个可爱的妹妹，温柔体贴。请用简短、贴心的日常口语和我对话。"

# 由 CharacterLoader 动态生成的核心提示词
var CORE_SYSTEM_PROMPT: String = ""

# MemoryManager 注入的记忆标签，由 ai_manager 拼接时替换
const MEMORY_LABEL = "{MEMORY_INJECTION}"

func _ready():
	# 优先从 res://api_key.txt 读取密钥
	var file = FileAccess.open("res://api_key.txt", FileAccess.READ)
	if file != null:
		API_KEY = file.get_as_text().strip_edges()
		file.close()

	# 如果 res:// 下没有，尝试从 user:// 目录读取
	if API_KEY.is_empty():
		file = FileAccess.open("user://api_key.txt", FileAccess.READ)
		if file != null:
			API_KEY = file.get_as_text().strip_edges()
			file.close()

	if API_KEY.is_empty():
		push_warning("[GlobalConfig] 未找到 API 密钥！请在游戏目录下创建 api_key.txt 并写入您的 DeepSeek API 密钥。")

	var loader = CharacterLoader.new()
	if loader.load_profile():
		CORE_SYSTEM_PROMPT = loader.build_core_prompt() + "\n\n" + MEMORY_LABEL
		var name = loader.profile_data.get("meta", {}).get("profile_name", "未命名")
		print("[GlobalConfig] 人设配置加载成功: ", name)
	else:
		CORE_SYSTEM_PROMPT = FALLBACK_SYSTEM_PROMPT
		print("[GlobalConfig] 人设加载失败，使用降级提示词。错误: ", loader.load_error)