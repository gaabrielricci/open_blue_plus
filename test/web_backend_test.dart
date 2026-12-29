// Run with: flutter test --platform chrome test/web_backend_test.dart
@TestOn('browser')
library;

import 'dart:js_interop';

import 'package:flutter_test/flutter_test.dart';
import 'package:open_blue_plus/platform_interface.dart';
import 'package:open_blue_plus/src/web/web_backend.dart';

@JS('eval')
external JSAny? _eval(String code);

/// Replaces `navigator.bluetooth` by a fake with one device, `dev`.
void _install({String availability = 'Promise.resolve(true)'}) => _eval('''
(() => {
  delete window.__openBluePlus;
  const gatt = {
    connected: false,
    async connect() { this.connected = true; return this; },
    disconnect() {
      if (!this.connected) return;
      this.connected = false;
      dev.dispatchEvent(new Event('gattserverdisconnected'));
    },
  };
  const dev = Object.assign(new EventTarget(), {id: 'dev', name: 'Fake', gatt});
  const bt = Object.assign(new EventTarget(), {
    getAvailability: () => $availability,
    requestDevice: async () => dev,
  });
  Object.defineProperty(navigator, 'bluetooth',
      {value: bt, configurable: true});
})()
''');

void _installNone() => _eval('''
Object.defineProperty(navigator, 'bluetooth',
    {value: undefined, configurable: true});
''');

const _false = 'Promise.resolve(false)';

Future<void> _connect(WebBleBackend b) async {
  await b.invoke('startScan', {});
  await b.invoke('connect', {'id': 'dev'});
}

void main() {
  tearDown(() => _eval('delete navigator.bluetooth'));

  test('without the API: not supported, unavailable', () async {
    _installNone();
    final b = WebBleBackend();
    expect(await b.invoke('isSupported', null), isFalse);
    expect(await b.invoke('getAdapterState', null), 'unavailable');
    await expectLater(
        b.invoke('startScan', {}),
        throwsA(
            isA<BleException>().having((e) => e.code, 'code', 'unavailable')));
  });

  test('available adapter: supported, on', () async {
    _install();
    final b = WebBleBackend();
    expect(await b.invoke('isSupported', null), isTrue);
    expect(await b.invoke('getAdapterState', null), 'on');
  });

  test('getAvailability() false: supported, off', () async {
    _install(availability: _false);
    final b = WebBleBackend();
    expect(await b.invoke('isSupported', null), isTrue);
    expect(await b.invoke('getAdapterState', null), 'off');
  });

  test('getAvailability() failing: supported, unknown', () async {
    _install(availability: 'Promise.reject(new Error("x"))');
    final b = WebBleBackend();
    expect(await b.invoke('isSupported', null), isTrue);
    expect(await b.invoke('getAdapterState', null), 'unknown');
  });

  test('a live connection overrides getAvailability() false', () async {
    _install(availability: _false);
    final b = WebBleBackend();
    final states = <Object?>[];
    b.events
        .where((e) => e['type'] == 'adapterState')
        .listen((e) => states.add(e['state']));
    await _connect(b);
    expect(await b.invoke('getAdapterState', null), 'on');
    expect(states, ['on']);

    await b.invoke('disconnect', {'id': 'dev'});
    expect(await b.invoke('getAdapterState', null), 'off');
  });

  test('availabilitychanged false still disconnects and reports off', () async {
    _install(availability: _false);
    final b = WebBleBackend();
    await _connect(b);
    final events = <Map<String, dynamic>>[];
    b.events.listen(events.add);
    _eval('''navigator.bluetooth.dispatchEvent(
        Object.assign(new Event('availabilitychanged'), {value: false}))''');
    await pumpEventQueue();
    expect(events, [
      {'type': 'adapterState', 'state': 'off'},
      {'type': 'connectionState', 'id': 'dev', 'connected': false},
    ]);
    expect(await b.invoke('getAdapterState', null), 'off');
  });
}
