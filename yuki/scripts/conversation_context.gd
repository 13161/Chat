# conversation_context.gd
# 存储并管理多轮对话历史
class_name ConversationContext
extends RefCounted

var messages: Array[Dictionary] = []

func add_message(role: String, content: String):
	messages.append({"role": role, "content": content})
	if messages.size() > 20:
		messages.pop_front()

func get_context_array() -> Array:
	return messages.duplicate()

func clear():
	messages.clear()
