import 'dart:js_interop';

@JS('window.ecoCycleMockGps')
external _MockBridge? get _bridge;

extension type _MockBridge(JSObject _) implements JSObject {
  external JSBoolean get connected;
  external JSString get stateJson;
  external JSPromise<JSString> request(JSString action, JSString payload);
}

bool get connected => _bridge?.connected.toDart ?? false;
String get stateJson => _bridge?.stateJson.toDart ?? '{}';
Future<String> request(String action, String payload) async {
  final bridge = _bridge;
  if (bridge == null || !connected) {
    throw StateError('Open EcoCycle in the mock GPS browser first.');
  }
  return (await bridge.request(action.toJS, payload.toJS).toDart).toDart;
}
