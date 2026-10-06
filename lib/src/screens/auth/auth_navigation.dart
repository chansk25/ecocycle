import 'package:flutter/material.dart';

import '../../app_routes.dart';
import '../../models/app_models.dart';

String routeForRole(LoginRole role) => switch (role) {
  LoginRole.customer => AppRoutes.subsystem,
  LoginRole.collector => AppRoutes.collector,
  LoginRole.admin => AppRoutes.admin,
};

void openAccount(BuildContext context, UserProfile profile) {
  Navigator.of(
    context,
  ).pushNamedAndRemoveUntil(routeForRole(profile.role), (_) => false);
}

void returnToLogin(BuildContext context, {String? email, String? message}) {
  Navigator.of(context).pushNamedAndRemoveUntil(
    AppRoutes.login,
    (_) => false,
    arguments: LoginArguments(email: email, message: message),
  );
}

class LoginArguments {
  const LoginArguments({this.email, this.message});
  final String? email;
  final String? message;
}
