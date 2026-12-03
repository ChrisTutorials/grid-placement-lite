## The dialog the Grid Placement editor actions report into.
##
## An [AcceptDialog] sizes its built-in label to the longest line in the
## message, and one report line carrying a node path is wider than the screen:
## the Setup Scene dialog opened across the whole monitor. The detail belongs in
## a bounded, wrapping, scrollable field instead, so the dialog stays the size
## of a dialog however long the report gets.
##
## [codeblock]
## var dialog := EditorReportDialog.build("Grid Placement Setup", message)
## base_control.add_child(dialog)
## dialog.popup_centered()
## [/codeblock]
class_name EditorReportDialog
extends RefCounted

## Size of the scrolling detail field. The dialog grows to this and no further;
## anything longer scrolls.
const FIELD_SIZE := Vector2(640, 340)


## Builds the report dialog. The caller owns it: add it to the editor's base
## control, connect [signal AcceptDialog.confirmed] to free it, and call
## [method Window.popup_centered] so it opens in the middle of the screen.
static func build(p_title: String, p_message: String) -> AcceptDialog:
	var dialog := AcceptDialog.new()
	dialog.title = p_title
	# Leave the built-in label empty: it is the part that sizes to the text.
	dialog.dialog_text = ""

	var scroll := ScrollContainer.new()
	scroll.name = "DetailScroll"
	scroll.custom_minimum_size = FIELD_SIZE
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL

	var detail := RichTextLabel.new()
	detail.name = "Detail"
	detail.bbcode_enabled = false
	detail.scroll_active = false
	# Wrap instead of widening, and grow downwards: the scroll container caps
	# the height, so a long report scrolls rather than covering the editor.
	detail.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	detail.fit_content = true
	detail.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	detail.text = p_message
	scroll.add_child(detail)

	dialog.add_child(scroll)
	return dialog
