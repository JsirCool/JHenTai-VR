import 'package:flutter/widgets.dart';

/// The active reader owns the binding until it leaves the navigator.
class VrPageTurn {
  static VrPageTurn? active;
  final ModalRoute<dynamic>? route;
  final VoidCallback next;
  final VoidCallback previous;
  VrPageTurn(this.route, this.next, this.previous);

  static bool available(bool overlay) =>
      !overlay && active?.route?.isCurrent == true;

  static void dispatch(String direction, bool overlay) {
    if (!available(overlay)) return;
    if (direction == 'next') active!.next();
    if (direction == 'prev') active!.previous();
  }

  void detach() {
    if (identical(active, this)) active = null;
  }
}
