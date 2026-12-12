import 'dart:io';

import 'package:cia_bridge/transfer_controller.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('points to the macOS Local Network setting on EHOSTUNREACH', () {
    const denied = SocketException(
      'Connection failed',
      osError: OSError('No route to host', 65),
    );
    expect(localNetworkHint(denied, isMacOS: true), contains('本地网络'));
    expect(localNetworkHint(denied, isMacOS: false), isNull);
    expect(
      localNetworkHint(
        const SocketException('x', osError: OSError('refused', 61)),
        isMacOS: true,
      ),
      isNull,
    );
  });
}
