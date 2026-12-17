// UserScript scripts: installed as plain .js files under the app's support
// directory, with an index.json remembering each script's download URL (the
// header's @name/@version/@match drive everything else).

import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

/// The `// ==UserScript==` header block's fields (lowercased keys).
class UserScriptMeta {
  const UserScriptMeta(this.fields);

  final Map<String, String> fields;

  String get name => fields['name'] ?? '';
  String get version => fields['version'] ?? '';
  List<String> get matches => fields.containsKey('match')
      ? fields['match']!.split(RegExp(r'\s+'))
      : const [];
  List<String> get includes => fields.containsKey('include')
      ? fields['include']!.split(RegExp(r'\s+'))
      : const [];
}

/// One installed script: its file and what the header says.
class InstalledUserScript {
  const InstalledUserScript({required this.path, required this.source, required this.meta, required this.url});

  final String path;
  final String source;
  final UserScriptMeta meta;

  /// The URL it was installed from (the update check refetches this).
  final String url;

  String get name => meta.name.isNotEmpty ? meta.name : path.split('/').last;
  String get version => meta.version;
}

/// Reads and writes the scripts directory. Plain statics: the management page
/// reloads after every change, and the WebView reads straight through.
abstract final class UserScripts {
  static Directory? _dir;
  static Map<String, dynamic>? _index;

  static Future<Directory> dir() async {
    final cached = _dir;
    if (cached != null) return cached;
    final support = await getApplicationSupportDirectory();
    return _dir = Directory('${support.path}/userscripts')..createSync(recursive: true);
  }

  static Future<Map<String, dynamic>> _indexMap() async {
    if (_index != null) return _index!;
    final file = File('${(await dir()).path}/index.json');
    if (file.existsSync()) {
      try {
        _index = jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
      } catch (_) {
        _index = {};
      }
    }
    return _index ??= {};
  }

  static Future<void> _writeIndex() async {
    final file = File('${(await dir()).path}/index.json');
    await file.writeAsString(jsonEncode(_index ?? {}));
  }

  /// A stable key for a URL: also the .js file name.
  static String keyOf(String url) {
    final bytes = utf8.encode(url);
    var h = 0x811c9dc5;
    for (final b in bytes) {
      h ^= b & 0xff;
      h = (h * 0x01000193) & 0x7fffffff;
    }
    return h.toRadixString(36);
  }

  static UserScriptMeta? parseHeader(String source) {
    final begin = source.indexOf('==UserScript==');
    if (begin < 0) return null;
    final end = source.indexOf('==/UserScript==', begin);
    final block = source.substring(begin, end < 0 ? source.length : end);
    final fields = <String, String>{};
    for (final line in block.split('\n')) {
      final m = RegExp(r'^\s*//\s*@(\S+)\s+(.*?)\s*$').firstMatch(line);
      if (m != null) fields[m.group(1)!.toLowerCase()] = m.group(2)!;
    }
    return UserScriptMeta(fields);
  }

  /// Every installed script, header-name alphabetical.
  static Future<List<InstalledUserScript>> list() async {
    final directory = await dir();
    final index = await _indexMap();
    final scripts = <InstalledUserScript>[];
    for (final entity in directory.listSync()) {
      if (entity is! File || !entity.path.endsWith('.js')) continue;
      final file = entity;
      final source = await file.readAsString();
      final meta = parseHeader(source) ?? const UserScriptMeta({});
      final key = file.uri.pathSegments.last.replaceAll('.js', '');
      scripts.add(InstalledUserScript(path: file.path, source: source, meta: meta, url: index[key] as String? ?? ''));
    }
    scripts.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    return scripts;
  }

  /// Downloads [url] and installs it. Returns the installed script.
  /// Throws [UserScriptDownloadError] with a human-readable reason.
  static Future<InstalledUserScript> install(String url) async {
    final response = await http
        .get(Uri.parse(url))
        .timeout(const Duration(seconds: 30), onTimeout: () => throw const UserScriptDownloadError('timeout'));
    if (response.statusCode != 200) {
      throw UserScriptDownloadError('HTTP ${response.statusCode}');
    }
    final source = utf8.decode(response.bodyBytes, allowMalformed: true);
    return save(url: url, source: source);
  }

  /// Writes [source] under [url]'s key (an update overwrites the same file).
  static Future<InstalledUserScript> save({required String url, required String source}) async {
    final directory = await dir();
    final key = keyOf(url);
    final file = File('${directory.path}/$key.js');
    await file.writeAsString(source, flush: true);
    final index = await _indexMap();
    index[key] = url;
    await _writeIndex();
    final meta = parseHeader(source) ?? const UserScriptMeta({});
    return InstalledUserScript(path: file.path, source: source, meta: meta, url: url);
  }

  static Future<void> delete(InstalledUserScript script) async {
    final file = File(script.path);
    if (file.existsSync()) await file.delete();
    final index = await _indexMap()..remove(keyOf(script.url));
    await _writeIndex();
  }
}

class UserScriptDownloadError implements Exception {
  const UserScriptDownloadError(this.reason);

  final String reason;

  @override
  String toString() => reason;
}

/// Whether [script] should run on [url]. No pattern at all: run everywhere
/// (forgiving, like most basic managers).
bool userScriptMatchesUrl(InstalledUserScript script, String url) {
  final patterns = [...script.meta.matches, ...script.meta.includes];
  if (patterns.isEmpty) return true;
  return patterns.any((pattern) => userScriptGlob(pattern).hasMatch(url));
}

/// A userscript pattern with only `*` wildcards (both @match and @include
/// are treated as a plain glob here — enough for basic scripts).
RegExp userScriptGlob(String pattern) {
  final body = RegExp.escape(pattern).replaceAll(r'\*', '.*');
  return RegExp('^$body\$', caseSensitive: false);
}

/// The whole page's injection: a bootstrap with the GM surface, each matching
/// script in its own IIFE, errors namespaced to the script.
String userScriptRuntime(List<InstalledUserScript> scripts) {
  final buffer = StringBuffer('(function(){');
  for (final script in scripts) {
    final key = UserScripts.keyOf(script.url.isEmpty ? script.path : script.url);
    final errorTag = jsonEncode('[UserScript: ${script.name}]');
    buffer
      ..write('try{(function(){')
      ..write("var GM_storeKey='__us_gm_$key';")
      ..write('var unsafeWindow=window;')
      ..write('var GM_info={script:{name:${jsonEncode(script.name)},version:${jsonEncode(script.version)}},version:"1.0"};')
      ..write(
        'function GM_addStyle(css){var s=document.createElement("style");'
        's.setAttribute("type","text/css");s.textContent=css;'
        '(document.head||document.documentElement).appendChild(s);return s;}',
      )
      ..write('function GM_setValue(k,v){try{localStorage.setItem(GM_storeKey+k,JSON.stringify(v===undefined?null:v));}catch(e){}}')
      ..write(
        'function GM_getValue(k,d){try{var v=localStorage.getItem(GM_storeKey+k);'
        'return v===null?d:JSON.parse(v);}catch(e){return d;}}',
      )
      ..write('function GM_deleteValue(k){try{localStorage.removeItem(GM_storeKey+k);}catch(e){}}')
      ..write(
        'function GM_listValues(){var out=[],p=GM_storeKey;for(var i=0;i<localStorage.length;i++){'
        'var k=localStorage.key(i);if(k&&k.indexOf(p)===0)out.push(k.slice(p.length));}return out;}',
      )
      ..write(
        'function GM_xmlhttpRequest(d){try{fetch(d.url,{method:d.method||"GET",'
        'headers:d.headers||undefined,body:d.data||undefined})'
        '.then(function(r){return r.text().then(function(t){'
        'd.onload&&d.onload({status:r.status,responseText:t,response:t,readyState:4});});})'
        '.catch(function(e){d.onerror&&d.onerror({error:String(e)});});}catch(e){d.onerror&&d.onerror({error:String(e)});}}',
      )
      ..write('function GM_registerMenuCommand(){}')
      ..write('function GM_notification(){}')
      ..write('function GM_openInTab(u){try{window.open(u,"_blank");}catch(e){}}')
      ..write('\n')
      ..write(script.source)
      ..write('\n})();}catch(e){console.error($errorTag,e);}');
  }
  buffer.write('})();');
  return buffer.toString();
}
