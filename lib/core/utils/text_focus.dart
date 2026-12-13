import 'package:flutter/widgets.dart';

/// True when keyboard focus is in a text field.
///
/// A TextField's focus node belongs to a `Focus` widget *inside*
/// [EditableText], so `primaryFocus.context.widget is EditableText` is never
/// true for one: the ancestors have to be checked too. App-wide key handlers
/// (tab digits, Space, Escape) call this so they don't eat typed characters.
bool isTextInputFocused() {
  final context = FocusManager.instance.primaryFocus?.context;
  if (context == null) return false;
  if (context.widget is EditableText) return true;
  return context.findAncestorWidgetOfExactType<EditableText>() != null;
}
