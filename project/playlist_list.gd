extends ItemList

signal reorder_requested(id: int, target: int, after: bool)


func _get_drag_data(at_position: Vector2) -> Variant:
	var index := get_item_at_position(at_position, true)
	if not is_editable() or index < 0:
		return null
	var preview := Label.new()
	preview.text = get_item_text(index)
	set_drag_preview(preview)
	return {"playlist": self, "id": get_item_metadata(index)}


func _can_drop_data(_at_position: Vector2, data: Variant) -> bool:
	return is_editable() and data is Dictionary and data.get("playlist") == self and get_item_count() > 0


func _drop_data(at_position: Vector2, data: Variant) -> void:
	var index := get_item_at_position(at_position)
	if index < 0:
		index = get_item_count() - 1
	var after := at_position.y + get_v_scroll_bar().value > get_item_rect(index).get_center().y
	reorder_requested.emit(data["id"], get_item_metadata(index), after)


func is_editable() -> bool:
	return mouse_filter != Control.MOUSE_FILTER_IGNORE
