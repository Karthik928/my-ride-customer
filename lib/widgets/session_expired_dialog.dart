import 'package:flutter/material.dart';

class SessionExpiredDialog extends StatelessWidget {
  final Future<void> Function() onLogin;

  const SessionExpiredDialog({
    super.key,
    required this.onLogin,
  });

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      child: AlertDialog(
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
        ),
        title: const Row(
          children: [
            Icon(
              Icons.lock_clock_rounded,
              color: Colors.red,
            ),
            SizedBox(width: 10),
            Text("Session Expired"),
          ],
        ),
        content: const Text(
          "Your login session has expired.\nPlease login again.",
        ),
        actions: [
          FilledButton(
            onPressed: onLogin,
            child: const Text("Login"),
          ),
        ],
      ),
    );
  }
}
