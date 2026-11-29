import 'package:sdp_transform/sdp_transform.dart' as sdp_transform;
import 'package:sip_ua/src/rtc_session.dart';
import 'package:test/test.dart';

/// tsip 그룹 통화 포커스 re-INVITE offer 꼴 (docs/2026-11-29-GROUP_CALL_STREAMS.md §2):
/// 내 줄(mid 0) 은 포커스 기준 recvonly, 다른 참가자 자리는 sendonly, 나간 사람은 inactive.
String _sdp(List<String> directions, {String? sessionDirection}) {
  final StringBuffer b = StringBuffer()
    ..write('v=0\r\n')
    ..write('o=- 1 2 IN IP4 203.0.113.1\r\n')
    ..write('s=tsip-conference\r\n')
    ..write('c=IN IP4 203.0.113.1\r\n')
    ..write('t=0 0\r\n');
  if (sessionDirection != null) b.write('a=$sessionDirection\r\n');
  for (int i = 0; i < directions.length; i++) {
    b
      ..write('m=audio 40000 UDP/TLS/RTP/SAVPF 111\r\n')
      ..write('a=mid:$i\r\n')
      ..write('a=rtpmap:111 opus/48000/2\r\n')
      ..write('a=${directions[i]}\r\n');
  }
  return b.toString();
}

bool _hold(List<String> directions, {String? sessionDirection}) =>
    RTCSession.isRemoteHoldOffer(sdp_transform
        .parse(_sdp(directions, sessionDirection: sessionDirection)));

void main() {
  group('isRemoteHoldOffer', () {
    test('포커스 offer — 내 줄 recvonly 뒤 다른 참가자 자리 sendonly·inactive 는 보류 아님', () {
      expect(_hold(<String>['recvonly', 'sendonly', 'sendonly']), isFalse);
      expect(_hold(<String>['recvonly', 'sendonly', 'inactive']), isFalse);
    });

    test('모든 줄이 sendonly·inactive 면 보류', () {
      expect(_hold(<String>['sendonly']), isTrue);
      expect(_hold(<String>['inactive', 'sendonly']), isTrue);
    });

    test('보통 1:1 sendrecv 는 보류 아님', () {
      expect(_hold(<String>['sendrecv']), isFalse);
    });

    test('줄에 방향이 없으면 세션 방향을 쓴다', () {
      final Map<String, dynamic> sdp =
          sdp_transform.parse(_sdp(<String>['sendrecv']));
      (sdp['media'] as List<dynamic>).first.remove('direction');
      sdp['direction'] = 'inactive';
      expect(RTCSession.isRemoteHoldOffer(sdp), isTrue);
    });
  });

  group('isFocusContact', () {
    test('RFC 4579 Contact ;isfocus', () {
      expect(
          RTCSession.isFocusContact(
              '<sip:room-abc@cvvcv.click;transport=ws>;isfocus'),
          isTrue);
      expect(RTCSession.isFocusContact('<sip:room-abc@cvvcv.click>; ISFOCUS'),
          isTrue);
    });

    test('보통 Contact 는 포커스 아님', () {
      expect(RTCSession.isFocusContact('<sip:024573634@10.0.0.2;transport=ws>'),
          isFalse);
      expect(RTCSession.isFocusContact('<sip:a@b>;isfocused'), isFalse);
      expect(RTCSession.isFocusContact(null), isFalse);
    });
  });

  group('ICE restart 판정 (re-INVITE answer 를 기다릴지)', () {
    const String before = 'v=0\r\no=- 1 2 IN IP4 0.0.0.0\r\ns=-\r\nt=0 0\r\n'
        'a=group:BUNDLE 0 1\r\nm=audio 9 UDP/TLS/RTP/SAVPF 111\r\n'
        'a=ice-ufrag:AbCd\r\na=ice-pwd:xxxxxxxxxxxxxxxxxxxxxxxx\r\na=mid:0\r\n'
        'm=video 9 UDP/TLS/RTP/SAVPF 102\r\na=ice-ufrag:AbCd\r\na=mid:1\r\n';

    test('ice-ufrag 를 읽는다 (CRLF, 첫 값)', () {
      expect(RTCSession.iceUfragOf(before), 'AbCd');
      expect(RTCSession.iceUfragOf('v=0\r\n'), isNull);
      expect(RTCSession.iceUfragOf(null), isNull);
    });

    test('ufrag 가 같으면 ICE restart 아님 — 포커스 re-INVITE 는 바로 답한다', () {
      final String after = '$before'
          'm=video 9 UDP/TLS/RTP/SAVPF 102\r\na=ice-ufrag:AbCd\r\na=mid:2\r\n';
      expect(
          RTCSession.isIceRestart(
              RTCSession.iceUfragOf(before), RTCSession.iceUfragOf(after)),
          isFalse);
    });

    test('ufrag 가 바뀌면 ICE restart — 수집을 기다린다', () {
      final String after = before.replaceAll('AbCd', 'WxYz');
      expect(
          RTCSession.isIceRestart(
              RTCSession.iceUfragOf(before), RTCSession.iceUfragOf(after)),
          isTrue);
    });

    test('처음 협상(이전 없음)이나 ufrag 를 못 읽으면 기다린다', () {
      expect(RTCSession.isIceRestart(null, 'AbCd'), isTrue);
      expect(RTCSession.isIceRestart('AbCd', null), isTrue);
    });
  });
}
