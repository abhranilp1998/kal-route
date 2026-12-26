import 'dart:js_interop';

@JS('kalRouteOptions')
external JSFunction? get _open;

bool openWebChoices() {
  if (_open == null) return false;
  _open!.callAsFunction();
  return true;
}
