import 'package:material_ui/material_ui.dart';
import 'package:tr_flutter_ui/tr_flutter_ui.dart';

/// The app's single short-operation feedback channel: the framework toast.
/// Half a second keeps it a confirmation flash rather than a message; the
/// persistent notices (cache failures, join requests) keep using the banner.
const feedbackToastDuration = Duration(milliseconds: 500);

void showFeedback(
  BuildContext context,
  String message, {
  SnackBarAction? action,
}) => showTrToast(
  context,
  message,
  action: action,
  duration: feedbackToastDuration,
);
