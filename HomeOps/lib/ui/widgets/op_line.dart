import 'package:material_ui/material_ui.dart';

import '../../services/home/home_service.dart';
import '../theme.dart';

/// The colour of an action's result line (1.5.1): confirmed green; sent
/// (accepted by a device that cannot report more, such as an Apple TV
/// opening an app) blue; skipped grey; otherwise red.
Color opColor(OpResult r) => switch (r.outcome) {
      OpOutcome.confirmed => AppColors.success,
      OpOutcome.sent => AppColors.info,
      OpOutcome.skipped => AppColors.neutral,
      _ => AppColors.danger,
    };

/// The line under a device while an action runs ([DeviceOp.label]) or after
/// it ended ([OpResult.line]).
Widget opText(DeviceOp op, {double size = 12, int maxLines = 2}) => Text(
      op.pending ? op.label : op.result!.line,
      style: TextStyle(fontSize: size, color: op.pending ? AppColors.info : opColor(op.result!)),
      maxLines: maxLines,
      overflow: TextOverflow.ellipsis,
    );
