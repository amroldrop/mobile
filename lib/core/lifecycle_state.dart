/// Lifecycle states representing the mobile client's connection to a Windows host.
enum ConnectionLifecycleState {
  disconnected,
  pairing,
  connecting,
  connected,
  transferring,
  connectionLost,
  reconnecting,
  sessionExpired,
}

extension ConnectionLifecycleStateX on ConnectionLifecycleState {
  String get label {
    switch (this) {
      case ConnectionLifecycleState.disconnected:
        return 'Not Connected';
      case ConnectionLifecycleState.pairing:
        return 'Pairing...';
      case ConnectionLifecycleState.connecting:
        return 'Connecting...';
      case ConnectionLifecycleState.connected:
        return 'Connected';
      case ConnectionLifecycleState.transferring:
        return 'Transferring';
      case ConnectionLifecycleState.connectionLost:
        return 'Connection Lost';
      case ConnectionLifecycleState.reconnecting:
        return 'Reconnecting...';
      case ConnectionLifecycleState.sessionExpired:
        return 'Session Expired';
    }
  }

  bool get isReadyForTransfer =>
      this == ConnectionLifecycleState.connected ||
      this == ConnectionLifecycleState.transferring;

  bool get isBusy =>
      this == ConnectionLifecycleState.pairing ||
      this == ConnectionLifecycleState.connecting ||
      this == ConnectionLifecycleState.reconnecting;
}
