import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Set by integration tests so they never touch the real library, settings or caches.
String? dataDirOverride;

/// Where Lumora keeps its database, cover cache and beat maps.
Future<String> dataDir() async {
  final d = dataDirOverride ?? (await getApplicationSupportDirectory()).path;
  Directory(d).createSync(recursive: true);
  return d;
}

Future<String> dataPath(String name) async => p.join(await dataDir(), name);
