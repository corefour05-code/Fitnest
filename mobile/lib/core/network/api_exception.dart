import 'package:dio/dio.dart';

/// Normalised API error. The backend always responds with
/// {"error": {"code": ..., "message": ..., "details": {...}}}.
class ApiException implements Exception {
  ApiException(this.message,
      {this.code = 'unknown', this.status = 0, this.fields = const {}});

  final String message;
  final String code;
  final int status;
  final Map<String, String> fields;

  bool get isNetwork => code == 'network_error';
  bool get isReadOnly => code == 'subscription_inactive';
  bool get isForbidden => status == 403;

  factory ApiException.fromDio(DioException e) {
    final res = e.response;
    if (res == null) {
      return ApiException(
          'Unable to reach the server. Check your connection and try again.',
          code: 'network_error');
    }
    final body = res.data;
    if (body is Map && body['error'] is Map) {
      final err = body['error'] as Map;
      final fields = <String, String>{};
      final details = err['details'];
      if (details is Map && details['fields'] is List) {
        for (final f in details['fields'] as List) {
          if (f is Map) {
            fields['${f['field']}'] =
                '${f['message']}'.replaceFirst('Value error, ', '');
          }
        }
      }
      return ApiException('${err['message']}',
          code: '${err['code']}', status: res.statusCode ?? 0, fields: fields);
    }
    return ApiException('Something went wrong. Please try again.',
        status: res.statusCode ?? 0);
  }

  @override
  String toString() => message;
}
