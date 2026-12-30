import 'package:flutter/widgets.dart';

/// Whether motion is to be reduced around [context]: as the widget says, or
/// else as the platform asks.
///
/// Android's "Remove animations" and iOS's "Reduce Motion" are two flags. The
/// oldest Flutter this package runs on has only the first of them in its
/// [MediaQuery], so the second is read where it comes from.
bool reducesMotion(BuildContext context, bool? own) =>
    own ??
    ((MediaQuery.maybeDisableAnimationsOf(context) ?? false) ||
        (View.maybeOf(context)
                ?.platformDispatcher
                .accessibilityFeatures
                .reduceMotion ??
            false));
