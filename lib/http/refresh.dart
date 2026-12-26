import 'package:PiliPlus/http/api.dart';
import 'package:PiliPlus/http/init.dart';
import 'package:PiliPlus/utils/accounts/account.dart';
import 'package:PiliPlus/utils/app_sign.dart';
import 'package:dio/dio.dart';

abstract final class RefreshHttp {
  // Share the transport, not logging, retry or automatic Set-Cookie interceptors.
  static Future<Map?> request(
    LoginAccount account,
    String url, {
    String? session,
  }) async {
    final info = url == Api.oauthInfo;
    final params = <String, dynamic>{
      'access_key': account.accessKey,
      if (!info) 'refresh_token': account.refresh,
      if (session != null) ...{'mid': account.mid, 'session': session},
    };
    AppSign.appSign(params);
    final client = Dio(Request.dio.options.copyWith(headers: account.headers))
      ..httpClientAdapter = Request.dio.httpClientAdapter;
    final cookies = await account.cookieJar.loadForRequest(Uri.parse(url));
    final response = await client.request(
      url,
      queryParameters: info ? params : null,
      data: info ? null : params,
      options: Options(
        method: info ? 'GET' : 'POST',
        followRedirects: false,
        contentType: Headers.formUrlEncodedContentType,
        headers: {
          'cookie': cookies.map((c) => '${c.name}=${c.value}').join('; '),
        },
      ),
    );
    final body = response.data;
    if (body is! Map || body['code'] != 0) return null;
    if (session != null) return body;
    return body['data'] is Map ? body['data'] as Map : null;
  }
}
