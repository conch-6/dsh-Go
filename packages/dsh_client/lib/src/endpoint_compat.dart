import 'errors.dart';

/// Only evidence that this exact Remote endpoint has no active export.
/// Permission, service lifecycle, protocol and business failures stay visible.
bool isRemoteEndpointAbsent(Object error, String endpoint) => switch (error) {
  DshHttpException(statusCode: 404) => true,
  DshRemoteException(code: 'gateway/invocation-unavailable', :final details) => details['endpoint'] == endpoint,
  _ => false,
};
