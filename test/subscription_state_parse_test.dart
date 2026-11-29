import 'package:sip_ua/src/grammar.dart';
import 'package:test/test.dart';

/// 그룹 통화 conference 구독이 끝날 때 오는 마지막 NOTIFY 의
/// `Subscription-State: terminated;reason=…` 은 reason 값만 남아야 한다 — 예전 포팅은
/// `['reason', '=', 값]` 배열을 통째로 넘겨 String 필드 대입에서 예외가 나고 NOTIFY
/// 처리(200 OK 포함)가 통째로 빠졌다.
void main() {
  test('terminated;reason=noresource → reason 은 문자열', () {
    final dynamic data =
        Grammar.parse('terminated;reason=noresource', 'Subscription_State');
    expect(data, isNot(-1));
    expect(data.state, 'terminated');
    expect(data.reason, 'noresource');
  });

  test('active;expires=600 은 그대로', () {
    final dynamic data =
        Grammar.parse('active;expires=600', 'Subscription_State');
    expect(data.state, 'active');
    expect(data.expires, 600);
  });
}
