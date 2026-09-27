import 'network_status.dart';

class ApiException implements Exception {
  final String message;
  final NetworkStatus status;

  const ApiException({
    required this.message,
    required this.status,
  });

  @override
  String toString() => message;
}

class NoInternetException extends ApiException {
  const NoInternetException()
      : super(
          message: "No internet connection.",
          status: NetworkStatus.offline,
        );
}

/// A request that ran past its ceiling.
///
/// Deliberately NOT named `TimeoutException`: `dart:async` already exports a
/// class by that name, and it is the one `Future.timeout` actually throws. A
/// local class of the same name shadows it in every file that imports this one
/// unprefixed, so `on TimeoutException` there would bind to this class, never
/// match the real thing, and let the timeout fall through to a generic handler
/// that shows the rider a raw exception string.
class RequestTimeoutException extends ApiException {
  const RequestTimeoutException()
      : super(
          message: "Connection timed out.",
          status: NetworkStatus.timeout,
        );
}

class SessionExpiredException extends ApiException {
  const SessionExpiredException()
      : super(
          message: "Your session has expired.",
          status: NetworkStatus.unauthorized,
        );
}

class ServerException extends ApiException {
  const ServerException(String message)
      : super(
          message: message,
          status: NetworkStatus.serverError,
        );
}
