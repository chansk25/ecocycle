// Offline visual QA entry point; the production entry point remains lib/main.dart.
import 'package:ecocycle/src/app.dart';
import 'package:flutter/material.dart';

import '../test/support/fake_auth_service.dart';

void main() => runApp(EcoCycleApp(authService: FakeAuthService()));
