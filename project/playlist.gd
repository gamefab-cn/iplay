extends RefCounted

enum RepeatMode { SEQUENTIAL, ALL, ONE }

var entries: Array[int] = []
var paths: Dictionary[int, String] = {}
var display_names: Dictionary[int, String] = {}
var errors: Dictionary[int, String] = {}
var current := 0
var repeat := RepeatMode.SEQUENTIAL
var shuffled := false

var _next_id := 1
var _remaining: Array[int] = []
var _history: Array[int] = []
var _history_index := -1


func replace(files: PackedStringArray) -> void:
	entries.clear()
	paths.clear()
	display_names.clear()
	errors.clear()
	current = 0
	_reset_shuffle()
	append(files)


func append(files: PackedStringArray) -> void:
	append_with_names(files, PackedStringArray())


func append_with_names(files: PackedStringArray, names: PackedStringArray) -> void:
	for i in range(files.size()):
		var path := files[i]
		entries.append(_next_id)
		paths[_next_id] = path
		if i < names.size() and not names[i].is_empty():
			display_names[_next_id] = names[i]
		if shuffled:
			_remaining.append(_next_id)
		_next_id += 1
	if shuffled:
		_remaining.shuffle()


func display_name(id: int) -> String:
	if display_names.has(id):
		return display_names[id]
	return paths.get(id, "").get_file()


func activate(id: int) -> void:
	if shuffled:
		_remaining.erase(id)
		_history.resize(_history_index + 1)
		_history.append(id)
		_history_index = _history.size() - 1
	current = id


func remove(id: int) -> void:
	entries.erase(id)
	paths.erase(id)
	display_names.erase(id)
	errors.erase(id)
	_remaining.erase(id)
	for index in range(_history.size() - 1, -1, -1):
		if _history[index] == id:
			_history.remove_at(index)
			if index <= _history_index:
				_history_index -= 1
	if current == id:
		current = 0


func move(id: int, target: int, after: bool) -> void:
	if id == target or not paths.has(id) or not paths.has(target):
		return
	entries.erase(id)
	entries.insert(entries.find(target) + int(after), id)


func set_shuffle(enabled: bool) -> void:
	shuffled = enabled
	_reset_shuffle()
	if enabled:
		_refill_shuffle()
		if current:
			activate(current)


func can_step(direction: int) -> bool:
	if not shuffled:
		return _ordered_item(direction) != 0
	if _history_index_in_direction(direction) != -1:
		return true
	return direction > 0 and (not _remaining.is_empty() or (
		repeat == RepeatMode.ALL and errors.size() < entries.size()
	))


func step(direction: int) -> int:
	if not shuffled:
		var id := _ordered_item(direction)
		if id:
			current = id
		return id
	var history_index := _history_index_in_direction(direction)
	if history_index != -1:
		_history_index = history_index
		current = _history[history_index]
		return current
	if direction < 0:
		return 0
	if _remaining.is_empty() and repeat == RepeatMode.ALL:
		_refill_shuffle()
		if _remaining.size() > 1 and _remaining[0] == current:
			_remaining.push_back(_remaining.pop_front())
	if _remaining.is_empty():
		return 0
	var id := _remaining[0]
	activate(id)
	return id


func mark_failed(id: int, reason: String) -> void:
	errors[id] = reason
	_remaining.erase(id)


func _ordered_item(direction: int) -> int:
	var count := entries.size()
	var index := entries.find(current)
	if index == -1 and direction < 0:
		return 0
	for attempt in range(count):
		index += direction
		if index < 0 or index >= count:
			if repeat != RepeatMode.ALL:
				return 0
			index = posmod(index, count)
		var id := entries[index]
		if not errors.has(id):
			return id
	return 0


func _history_index_in_direction(direction: int) -> int:
	var boundary := _history.size() if direction > 0 else -1
	for index in range(_history_index + direction, boundary, direction):
		if not errors.has(_history[index]):
			return index
	return -1


func _reset_shuffle() -> void:
	_remaining.clear()
	_history.clear()
	_history_index = -1


func _refill_shuffle() -> void:
	_remaining.clear()
	for id in entries:
		if not errors.has(id):
			_remaining.append(id)
	_remaining.shuffle()


func ordered_paths() -> PackedStringArray:
	var result := PackedStringArray()
	for id in entries:
		if paths.has(id):
			result.append(paths[id])
	return result


func current_index() -> int:
	return entries.find(current) if current != 0 else -1
