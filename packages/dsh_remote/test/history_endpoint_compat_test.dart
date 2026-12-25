import 'dart:async';

import 'package:dsh_client/dsh_client.dart';
import 'package:dsh_remote/src/carrier/tunnel_carrier.dart';
import 'package:dsh_remote/src/channel/rpc_client.dart';
import 'package:dsh_remote/src/channel/secure_channel.dart';
import 'package:test/test.dart';

const _page = 'session/page';
const _events = 'session/events';

class _Rpc implements RemoteRpcClient {
  _Rpc(this.reply);

  final Object? Function(String endpoint) reply;
  final calls = <Map<String, Object?>>[];
  final _done = Completer<SecureChannelClosed>();
  final _events = StreamController<RemoteEvent>.broadcast();

  @override
  Future<SecureChannelClosed> get done => _done.future;
  @override
  Stream<RemoteEvent> get events => _events.stream;
  @override
  bool get isClosed => _done.isCompleted;

  @override
  Future<Object?> call(
    String method,
    Object? params, {
    Duration? timeout,
  }) async {
    expect(method, 'harness.remote.call');
    final request = params! as Map<String, Object?>;
    calls.add(request);
    return reply(request['endpoint']! as String);
  }

  @override
  Future<void> close() async {
    if (isClosed) return;
    _done.complete(
      const SecureChannelClosed(
        'CLIENT_CLOSED',
        'test finished',
        retryable: false,
      ),
    );
    await _events.close();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

const _ok = {
  'ok': true,
  'value': {
    'records': [
      {
        'type': 'event',
        'event': {
          'seq': 4,
          'time': 1000,
          'type': 'turn/start',
          'data': {'turn': 2},
        },
      },
    ],
    'cursor': 7,
    'hasMore': true,
  },
};

const _missing = {
  'ok': false,
  'error': {
    'code': 'gateway/invocation-unavailable',
    'message': 'no active Remote method exports this endpoint',
    'details': {'endpoint': _page},
  },
};

DshClient _client(_Rpc rpc, String? version) {
  final carrier = RemoteTunnelCarrier(
    hostId: 'host',
    open: (_) async =>
        RemoteHostSession(rpc: rpc, capabilities: [], harnessVersion: version),
  );
  final client = DshClient.withCarrier(carrier);
  addTearDown(client.close);
  return client;
}

void main() {
  test('old remote plugin keeps exactly one page request', () async {
    final host = _Rpc((endpoint) {
      if (endpoint != _page) throw StateError('Old plugin only knows page');
      return _ok;
    });
    final client = _client(host, '0.3.0-rc.2');
    final result = await client.history('s', throughSeq: 7, beforeSeq: 5);
    expect(result.events.single.seq, 4);
    expect(host.calls.single['endpoint'], _page);
  });

  for (final directError in [false, true]) {
    test(
      'alpha remote gateway supports events after exact page absence (direct error=$directError)',
      () async {
        final host = _Rpc((endpoint) {
          if (endpoint == _events) return _ok;
          if (directError) {
            throw const RemoteRpcException(
              'gateway/invocation-unavailable',
              'no active Remote method exports this endpoint',
              details: {'endpoint': _page},
            );
          }
          return _missing;
        });
        final client = _client(host, '0.4.0-alpha.1');
        expect(client.supportsEndpoint(_events), isTrue);
        final result = await client.history('s', throughSeq: 7, beforeSeq: 5);
        expect(result.events.single.seq, 4);
        expect(result.hasMore, isTrue);
        expect(host.calls.map((c) => c['endpoint']), [_page, _events]);
        expect(host.calls.first['payload'], host.calls.last['payload']);
        expect(host.calls.last['payload'], {
          'args': {
            'request': {
              'address': {'kind': 'session', 'sessionId': 's'},
              'throughSeq': 7,
              'beforeSeq': 5,
            },
          },
        });
      },
    );
  }

  test('remote policy refusal is not an endpoint-absence retry', () async {
    final host = _Rpc(
      (_) => throw const RemoteRpcException(
        'METHOD_NOT_ALLOWED',
        'remote policy refused',
      ),
    );
    final client = _client(host, '0.4.0-alpha.1');
    await expectLater(
      client.history('s', throughSeq: 7),
      throwsA(
        isA<DshRemoteException>().having(
          (e) => e.code,
          'code',
          'METHOD_NOT_ALLOWED',
        ),
      ),
    );
    expect(host.calls.single['endpoint'], _page);
  });
}
