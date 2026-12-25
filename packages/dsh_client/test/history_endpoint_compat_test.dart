import 'package:dsh_client/dsh_client.dart';
import 'package:test/test.dart';

import 'support/fake_dsh.dart';

const _page = 'session/page';
const _events = 'session/events';
const _missingPage = DshRemoteException(
  'gateway/invocation-unavailable',
  'no active Remote method exports this endpoint',
  {'endpoint': _page},
);

Map<String, Object?> _reply(List<int> seqs, bool hasMore) => {
  'records': [
    for (final seq in seqs)
      {
        'type': 'event',
        'event': {
          'seq': seq,
          'time': 1000 + seq,
          'type': 'turn/start',
          'data': {'turn': seq, 'label': 'event-$seq'},
        },
      },
  ],
  'cursor': 9,
  'hasMore': hasMore,
};

class _Carrier extends DshCarrier {
  _Carrier(this.read, {this.allowed = const {_page, _events}});

  final RpcResult Function(String, Map<String, Object?>) read;
  final Set<String> allowed;
  final calls = <(String, Map<String, Object?>)>[];

  @override
  String get kind => 'test';

  @override
  DshTracer? get tracer => null;

  @override
  bool allowsEndpoint(String endpoint) => allowed.contains(endpoint);

  @override
  Future<RpcResult> call(String endpoint, Map<String, Object?> args, {Duration? timeout}) async {
    calls.add((endpoint, args));
    if (!allowsEndpoint(endpoint)) {
      return RpcError(DshRemoteException('METHOD_NOT_ALLOWED', 'Carrier does not allow it', {'endpoint': endpoint}));
    }
    return read(endpoint, args);
  }

  @override
  Future<DshMuxLink> openLink(MuxOptions options) => throw StateError('History must not start a follow.');

  @override
  Future<void> close() async {}
}

void main() {
  test('old page host and old carrier require one unchanged, passive request', () async {
    final carrier = _Carrier((_, _) => RpcOk(_reply([5, 6], true)), allowed: {_page});
    final client = DshClient.withCarrier(carrier);
    addTearDown(client.close);
    final page = await client.history('s1', throughSeq: 9, beforeSeq: 7);
    expect(page.events.map((e) => e.seq), [5, 6]);
    expect(page.hasMore, isTrue);
    expect(carrier.calls.single.$1, _page);
    expect(carrier.calls.single.$2, {
      'request': {
        'address': {'kind': 'session', 'sessionId': 's1'},
        'throughSeq': 9,
        'beforeSeq': 7,
      },
    });
  });

  for (final address in ['session', 'subagent']) {
    test('alpha host exact endpoint absence: preserves $address, cut, budgets and backward page order', () async {
      final carrier = _Carrier((endpoint, args) {
        if (endpoint == _page) return const RpcError(_missingPage);
        final request = args['request']! as Map;
        return RpcOk(request['beforeSeq'] == 7 ? _reply([5, 6], true) : _reply([0, 4], false));
      });
      final client = DshClient.withCarrier(carrier);
      addTearDown(client.close);
      final id = address == 'session' ? 's1' : 'child';
      final expectedAddress = address == 'session'
          ? {'kind': 'session', 'sessionId': id}
          : const SubagentAddress(
              parentSessionId: 'parent',
              childSessionId: 'child',
              mode: SubagentMode.continuable,
            ).toJson();
      if (address == 'subagent') {
        client.routeSubagent(
          const SubagentAddress(parentSessionId: 'parent', childSessionId: 'child', mode: SubagentMode.continuable),
        );
      }
      final first = await client.history(
        id,
        throughSeq: 9,
        beforeSeq: 7,
        maxMessages: 3,
        turnWindow: const TurnWindow(2, 1),
      );
      final second = await client.history(
        id,
        throughSeq: 9,
        beforeSeq: first.events.first.seq,
        maxMessages: 3,
        turnWindow: const TurnWindow(2, 1),
      );
      expect(first.hasMore, isTrue);
      expect(second.hasMore, isFalse);
      final all = [...second.events, ...first.events];
      expect(all.map((e) => e.seq), [0, 4, 5, 6]);
      expect(all.map((e) => e.data['label']), ['event-0', 'event-4', 'event-5', 'event-6']);
      expect(carrier.calls.map((c) => c.$1), [_page, _events, _page, _events]);
      for (final (offset, before) in [(0, 7), (2, 5)]) {
        final expected = {
          'request': {
            'address': expectedAddress,
            'throughSeq': 9,
            'beforeSeq': before,
            'maxMessages': 3,
            'turnWindow': {'minMessages': 2, 'minTurns': 1},
          },
        };
        expect(carrier.calls[offset].$2, expected);
        expect(carrier.calls[offset + 1].$2, expected);
        expect(identical(carrier.calls[offset].$2, carrier.calls[offset + 1].$2), isTrue);
      }
    });
  }

  test('carrier that exposes only events does not call the refused page route', () async {
    final carrier = _Carrier((_, _) => RpcOk(_reply([0], false)), allowed: {_events});
    final client = DshClient.withCarrier(carrier);
    addTearDown(client.close);
    final result = await client.history('s', throughSeq: 0);
    expect(result.events.single.seq, 0);
    expect(carrier.calls.single.$1, _events);
    expect(carrier.calls.single.$2, {
      'request': {
        'address': {'kind': 'session', 'sessionId': 's'},
        'throughSeq': 0,
      },
    });
  });

  test('empty history and before zero remain an empty page, not a second lookup', () async {
    final carrier = _Carrier((_, _) => RpcOk(_reply([], false)));
    final client = DshClient.withCarrier(carrier);
    addTearDown(client.close);
    final result = await client.history('empty', throughSeq: -1, beforeSeq: 0);
    expect(result.events, isEmpty);
    expect(result.hasMore, isFalse);
    expect(carrier.calls.single.$1, _page);
    expect(carrier.calls.single.$2, {
      'request': {
        'address': {'kind': 'session', 'sessionId': 'empty'},
        'throughSeq': -1,
        'beforeSeq': 0,
      },
    });
  });

  test('HTTP endpoint 404 can recover with the identical request to events', () async {
    final host = await FakeDsh.start();
    addTearDown(host.close);
    host.handlers[_events] = (_) => {
      'ok': true,
      'value': _reply([8], false),
    };
    final client = await DshClient.connect(baseUri: host.baseUri, token: FakeDsh.token, startMux: false);
    addTearDown(client.close);
    final result = await client.history('s', throughSeq: 9, beforeSeq: 9);
    expect(result.events.single.seq, 8);
    final requests = host.rpcCalls.where((r) => r['method'] == _page || r['method'] == _events).toList();
    expect(requests.map((r) => r['method']), [_page, _events]);
    expect(requests.first['payload'], requests.last['payload']);
  });

  for (final error in <DshException>[
    const DshRemoteException('gateway/invocation-unavailable', 'not page', {'endpoint': 'session/follow'}),
    const DshRemoteException('gateway/invocation-unavailable', 'ambiguous'),
    const DshRemoteException('remote-access/denied', 'not authorized', {'endpoint': _page}),
    const DshRemoteException('METHOD_NOT_ALLOWED', 'not authorized', {'endpoint': _page, 'remote': true}),
    const DshRemoteException('gateway/arguments-invalid', 'invalid', {'endpoint': _page}),
    const DshRemoteException('gateway/bad-request', 'through cursor beyond observed tail', {'endpoint': _page}),
    const DshRemoteException('session/not-found', 'no permission or missing'),
    const DshRemoteException('RPC_TIMEOUT', 'timeout', {'endpoint': _page}),
    const DshHttpException(401, 'authentication'),
    const DshHttpException(403, 'fence'),
    const DshHttpException(500, 'host failure'),
    const DshTransportException('offline'),
    const DshProtocolException('bad envelope'),
    const DshClosedException(),
  ]) {
    test('does not fallback after ${error.runtimeType}: ${error.message}', () async {
      final carrier = _Carrier((endpoint, _) {
        if (endpoint == _events) throw StateError('Unexpected second request');
        if (error is DshRemoteException) return RpcError(error);
        throw error;
      });
      final client = DshClient.withCarrier(carrier);
      addTearDown(client.close);
      await expectLater(client.history('s', throughSeq: 9), throwsA(same(error)));
      expect(carrier.calls.map((c) => c.$1), [_page]);
    });
  }

  test('does not fall back when events are denied by the carrier', () async {
    final carrier = _Carrier((_, _) => const RpcError(_missingPage), allowed: {_page});
    final client = DshClient.withCarrier(carrier);
    addTearDown(client.close);
    await expectLater(client.history('s', throughSeq: 9), throwsA(same(_missingPage)));
    expect(carrier.calls.map((c) => c.$1), [_page]);
  });

  test('failed alternate is terminal and preserves its own error', () async {
    const denied = DshRemoteException('remote-access/denied', 'role not migrated yet', {'endpoint': _events});
    final carrier = _Carrier((endpoint, _) => RpcError(endpoint == _page ? _missingPage : denied));
    final client = DshClient.withCarrier(carrier);
    addTearDown(client.close);
    await expectLater(client.history('s', throughSeq: 9), throwsA(same(denied)));
    expect(carrier.calls.map((c) => c.$1), [_page, _events]);
  });
}
