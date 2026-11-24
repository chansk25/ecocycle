bool get connected => false;
String get stateJson => '{}';
Future<String> request(String action, String payload) =>
    Future.error(StateError('Open EcoCycle in the mock GPS browser first.'));
