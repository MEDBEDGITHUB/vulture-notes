import 'dart:io';

/// Applies source-level branding for platforms whose packagers cannot select
/// assets from Flutter's `--flavor` value themselves.
///
/// CI always starts from a clean checkout, so production builds keep the
/// checked-in stable assets while nightly builds call this script before the
/// native build starts.
void main(List<String> arguments) {
  if (arguments.length != 2) {
    stderr.writeln(
      'Usage: dart run tools/apply_branding.dart <flavor> <platform>',
    );
    exitCode = 64;
    return;
  }

  final flavor = arguments[0].toLowerCase();
  final platform = arguments[1].toLowerCase();
  if (!const {'nightly', 'development', 'dev'}.contains(flavor)) {
    stdout.writeln('Keeping production branding for $platform.');
    return;
  }

  final repositoryRoot = File.fromUri(Platform.script).parent.parent;
  final appRoot = Directory.fromUri(repositoryRoot.uri.resolve('app/'));
  switch (platform) {
    case 'windows':
      _replaceAll(_file(appRoot, 'pubspec.yaml'), {
        'display_name: Vulture Notes': 'display_name: Vulture Notes Nightly',
        'logo_path: images/logo.png': 'logo_path: images/nightly.png',
      });
    case 'linux':
      for (final size in const [128, 256]) {
        _copy(
          _file(appRoot, 'linux/branding/nightly-$size.png'),
          _file(
            appRoot,
            'linux/debian/usr/share/icons/hicolor/$size'
            'x$size/apps/ru.tgrk.vulturenotes.png',
          ),
        );
      }
      _replaceAll(
        _file(
          appRoot,
          'linux/debian/usr/share/applications/vulture-notes.desktop',
        ),
        {'Name=Vulture Notes': 'Name=Vulture Notes Nightly'},
      );
      _replaceAll(
        _file(
          appRoot,
          'linux/debian/usr/share/metainfo/ru.tgrk.vulturenotes.appdata.xml',
        ),
        {'<name>Vulture Notes</name>': '<name>Vulture Notes Nightly</name>'},
      );
      _replaceAll(_file(appRoot, 'linux/rpm/vulture-notes.desktop'), {
        'Name=Vulture Notes': 'Name=Vulture Notes Nightly',
        'images/logo.svg': 'images/nightly.svg',
      });
    case 'macos':
      final iconDirectory = _directory(
        appRoot,
        'macos/Runner/Assets.xcassets/AppIcon.appiconset',
      );
      for (final size in const [16, 32, 64, 128, 256, 512, 1024]) {
        _copy(
          _file(appRoot, 'web_nightly/ios/$size.png'),
          _file(iconDirectory, 'app_icon_$size.png'),
        );
      }
      _replaceAll(_file(appRoot, 'macos/Runner/Configs/AppInfo.xcconfig'), {
        'APP_DISPLAY_NAME = Vulture Notes':
            'APP_DISPLAY_NAME = Vulture Notes Nightly',
      });
    case 'ios':
      _copy(
        _file(appRoot, 'web_nightly/ios/1024.png'),
        _file(
          appRoot,
          'ios/Runner/Assets.xcassets/AppIcon.appiconset/logo1024.png',
        ),
      );
      _replaceAll(_file(appRoot, 'ios/Runner/Info.plist'), {
        '<string>Vulture Notes</string>':
            '<string>Vulture Notes Nightly</string>',
      });
    default:
      stderr.writeln('Unsupported branding platform: $platform');
      exitCode = 64;
      return;
  }
  stdout.writeln('Applied Vulture Notes Nightly branding for $platform.');
}

File _file(Directory root, String relativePath) =>
    File.fromUri(root.uri.resolve(relativePath));

Directory _directory(Directory root, String relativePath) =>
    Directory.fromUri(root.uri.resolve('$relativePath/'));

void _copy(File source, File destination) {
  if (!source.existsSync()) {
    throw StateError('Missing branding asset: ${source.path}');
  }
  source.copySync(destination.path);
}

void _replaceAll(File file, Map<String, String> replacements) {
  var content = file.readAsStringSync();
  for (final MapEntry(key: from, value: to) in replacements.entries) {
    content = content.replaceAll(to, from);
    if (!content.contains(from)) {
      throw StateError(
        'Expected branding value not found in ${file.path}: $from',
      );
    }
    content = content.replaceAll(from, to);
  }
  file.writeAsStringSync(content);
}
