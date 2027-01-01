// Picks which LAN address to show. Covers Wi-Fi, hotspot-only, and mobile
// data tunnels, without needing a real network stack.
import 'package:flutter_test/flutter_test.dart';
import 'package:local_chat/services/local_host.dart';

({String name, String ip}) _c(String name, String ip) => (name: name, ip: ip);

void main() {
  test('no candidates gives no address', () {
    expect(LocalHost.pickPreferredIp(const []), isNull);
  });

  test('Wi-Fi wlan0 is preferred over everything else', () {
    expect(
      LocalHost.pickPreferredIp([_c('ap0', '192.168.43.1'), _c('wlan0', '192.168.1.23')]),
      '192.168.1.23',
    );
  });

  test('hotspot only: the hotspot address is used when no Wi-Fi exists', () {
    expect(
      LocalHost.pickPreferredIp([_c('rmnet_data0', '10.20.30.40'), _c('ap0', '192.168.43.1')]),
      '192.168.43.1',
    );
    expect(
      LocalHost.pickPreferredIp([_c('swlan0', '192.168.49.1'), _c('rndis0', '10.0.0.5')]),
      '192.168.49.1',
    );
  });

  test('hotspot address on an unusual name is still recognised', () {
    expect(LocalHost.pickPreferredIp([_c('eth9', '10.0.0.9'), _c('mystery', '192.168.7.1')]), '192.168.7.1');
  });

  test('ranges inside a group: 192.168 beats 10/8 beats 172.16/12', () {
    expect(LocalHost.pickPreferredIp([_c('wlan0', '10.1.1.5'), _c('wlan1', '192.168.0.9')]), '192.168.0.9');
    expect(LocalHost.pickPreferredIp([_c('wlan0', '172.20.1.5'), _c('wlan1', '10.1.1.5')]), '10.1.1.5');
  });

  test('only x.1 gateway addresses count as hotspot', () {
    expect(LocalHost.isHotspotAddress('10.20.30.40'), isFalse);
    expect(LocalHost.isHotspotAddress('192.168.1.23'), isFalse);
    expect(LocalHost.isHotspotAddress('192.168.43.1'), isTrue);
  });
}
