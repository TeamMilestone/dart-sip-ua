import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:sip_ua/src/sip_ua_helper.dart';
import '../logger.dart';

typedef OnMessageCallback = void Function(dynamic msg);
typedef OnCloseCallback = void Function(int? code, String? reason);
typedef OnOpenCallback = void Function();

class SIPUAWebSocketImpl {
  SIPUAWebSocketImpl(this._url, this.messageDelay);

  final String _url;
  WebSocket? _socket;
  OnOpenCallback? onOpen;
  OnMessageCallback? onMessage;
  OnCloseCallback? onClose;
  final int messageDelay;
  bool _closeNotified = false;

  // `await WebSocket.connect` 동안 [_socket] 은 null 이라 readyState 로는 연결 중임을
  // 알 수 없다. 그래서 연결 중 connect() 가 또 불리면 소켓이 둘 열려 둘 다 살아
  // 있었다 (2026-11-29, 통화 중 Wi-Fi→5G: CONNECTED 두 번, 재등록 408).
  bool _connecting = false;
  // 연결 중에 close() 됨 — 늦게 열리면 바로 닫고 onOpen 을 알리지 않는다.
  bool _abandoned = false;

  // onError 후 onDone 이 이어져도 onClose 는 한 번만 전달한다.
  void _notifyClose(int? code, String? reason) {
    if (_closeNotified) return;
    _closeNotified = true;
    onClose?.call(code, reason);
  }

  void connect(
      {Iterable<String>? protocols,
      required WebSocketSettings webSocketSettings}) async {
    handleQueue();
    logger.i('connect $_url, ${webSocketSettings.extraHeaders}, $protocols');
    _connecting = true;
    try {
      WebSocket socket;
      if (webSocketSettings.allowBadCertificate) {
        /// Allow self-signed certificate, for test only.
        socket = await _connectForBadCertificate(_url, webSocketSettings);
      } else {
        socket = await WebSocket.connect(_url,
            protocols: protocols, headers: webSocketSettings.extraHeaders);
      }
      _connecting = false;
      if (_abandoned) {
        logger.w('WebSocket opened after close() — closing it');
        socket.close();
        return;
      }
      _socket = socket;

      onOpen?.call();
      // half-open(FIN 없는 단절) 소켓은 이벤트가 영영 오지 않아 감지 불가.
      // ping 무응답 시 Dart 가 소켓을 닫아 onDone 으로 승격시킨다.
      _socket!.pingInterval = const Duration(seconds: 30);
      _socket!.listen((dynamic data) {
        onMessage?.call(data);
      }, onError: (Object error) {
        logger.e('WebSocket stream error: $error');
        _notifyClose(500, error.toString());
      }, onDone: () {
        _notifyClose(_socket!.closeCode, _socket!.closeReason);
      });
    } catch (e) {
      _connecting = false;
      if (_abandoned) return;
      _notifyClose(500, e.toString());
    }
  }

  final StreamController<dynamic> queue = StreamController<dynamic>.broadcast();
  void handleQueue() async {
    queue.stream.asyncMap((dynamic event) async {
      await Future<void>.delayed(Duration(milliseconds: messageDelay));
      return event;
    }).listen((dynamic event) async {
      _socket!.add(event);
      logger.d('send: \n\n$event');
    });
  }

  void send(dynamic data) async {
    if (_socket != null) {
      queue.add(data);
    }
  }

  void close() {
    if (_connecting) _abandoned = true;
    if (_socket != null) _socket!.close();
  }

  bool isConnecting() {
    return _connecting ||
        (_socket != null && _socket!.readyState == WebSocket.connecting);
  }

  /// For test only.
  Future<WebSocket> _connectForBadCertificate(
      String url, WebSocketSettings webSocketSettings) async {
    try {
      Random r = Random();
      String key = base64.encode(List<int>.generate(16, (_) => r.nextInt(255)));
      SecurityContext securityContext = SecurityContext();
      HttpClient client = HttpClient(context: securityContext);

      if (webSocketSettings.userAgent != null) {
        client.userAgent = webSocketSettings.userAgent;
      }

      client.badCertificateCallback =
          (X509Certificate cert, String host, int port) {
        logger.w('Allow self-signed certificate => $host:$port. ');
        return true;
      };

      Uri parsed_uri = Uri.parse(url);
      Uri uri = parsed_uri.replace(
          scheme: parsed_uri.scheme == 'wss' ? 'https' : 'http');

      HttpClientRequest request =
          await client.getUrl(uri); // form the correct url here
      request.headers.add('Connection', 'Upgrade', preserveHeaderCase: true);
      request.headers.add('Upgrade', 'websocket', preserveHeaderCase: true);
      request.headers.add('Sec-WebSocket-Version', '13',
          preserveHeaderCase: true); // insert the correct version here
      request.headers.add('Sec-WebSocket-Key', key.toLowerCase(),
          preserveHeaderCase: true);
      request.headers
          .add('Sec-WebSocket-Protocol', 'sip', preserveHeaderCase: true);

      webSocketSettings.extraHeaders.forEach((String key, dynamic value) {
        request.headers.add(key, value, preserveHeaderCase: true);
      });

      HttpClientResponse response = await request.close();
      Socket socket = await response.detachSocket();
      WebSocket webSocket = WebSocket.fromUpgradedSocket(
        socket,
        protocol: 'sip',
        serverSide: false,
      );

      return webSocket;
    } catch (e) {
      logger.e('error $e');
      rethrow;
    }
  }
}
