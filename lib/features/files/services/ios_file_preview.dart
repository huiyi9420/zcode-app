import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';

enum NativePreviewKind { html, image, media }

const _imageExts = {
  'png',
  'jpg',
  'jpeg',
  'gif',
  'webp',
  'heic',
  'heif',
  'tif',
  'tiff',
  'bmp',
};
const _mediaExts = {
  'mp4',
  'm4v',
  'mov',
  'mp3',
  'm4a',
  'aac',
  'wav',
  'caf',
  'aif',
  'aiff',
  'flac',
};

String previewExtension(String path) {
  final name = path.split(RegExp(r'[/\\]')).last.toLowerCase();
  final dot = name.lastIndexOf('.');
  return dot > 0 ? name.substring(dot + 1) : '';
}

// Keep the visible remote basename, never a remote path or hidden dot entry.
String previewBasename(String path) {
  final name = path.split(RegExp(r'[/\\]')).last;
  final unsafe = RegExp(r'[\x00-\x1f\x7f]');
  final safe = name.replaceAll(unsafe, '_').trim();
  if (safe.isNotEmpty && !safe.startsWith('.') && safe.length <= 80) {
    return safe;
  }
  final ext = previewExtension(path);
  return RegExp(r'^[a-z0-9]{1,12}$').hasMatch(ext) ? '文件.$ext' : '文件';
}

NativePreviewKind? nativePreviewKind(String path) {
  final extension = previewExtension(path);
  if (extension == 'html' || extension == 'htm') return NativePreviewKind.html;
  if (_imageExts.contains(extension)) return NativePreviewKind.image;
  if (_mediaExts.contains(extension)) return NativePreviewKind.media;
  return null;
}

typedef PreviewRpc =
    Future<Object?> Function(String method, Map<String, Object> arguments);

const previewMaxBinaryBytes = 32 * 1024 * 1024;
const _chunkBytes = 256 * 1024;

class RemotePreviewException implements Exception {
  const RemotePreviewException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Reads the same bounded raw range API used by the web client's file viewer.
/// Always writes incrementally to an app-owned temporary file.
Future<void> downloadPreviewFile({
  required String remotePath,
  required File destination,
  required PreviewRpc call,
  required bool Function() isActive,
}) async {
  void ensureActive() {
    if (!isActive()) throw const RemotePreviewException('预览已取消');
  }

  Future<int> readSize() async {
    ensureActive();
    final stat = await call('stat', {'path': remotePath});
    ensureActive();
    if (stat is! Map || stat['size'] is! int) {
      throw const RemotePreviewException('桌面端未返回文件大小');
    }
    return stat['size'] as int;
  }

  final size = await readSize();
  if (size <= 0) throw const RemotePreviewException('文件为空');
  if (size > previewMaxBinaryBytes) {
    throw const RemotePreviewException('文件超过 32 MB，暂不支持远程预览');
  }

  final output = await destination.open(mode: FileMode.write);
  try {
    for (var offset = 0; offset < size;) {
      ensureActive();
      final length = (size - offset).clamp(0, _chunkBytes);
      final bytes = await call('readFileRange', {
        'path': remotePath,
        'offset': offset,
        'length': length,
      });
      ensureActive();
      if (bytes is! Uint8List || bytes.isEmpty || bytes.length > length) {
        throw const RemotePreviewException('桌面端未返回完整的文件数据');
      }
      await output.writeFrom(bytes);
      offset += bytes.length;
    }
    if (await readSize() != size) {
      throw const RemotePreviewException('文件在读取时发生变化，请重试');
    }
  } finally {
    await output.close();
  }
}

/// Read only the requested source prefix. Binary ranges keep UTF-8 characters
/// intact across chunk boundaries instead of decoding each response separately.
Future<({String text, bool truncated})> readSourcePrefix({
  required String remotePath,
  required int limit,
  required PreviewRpc call,
  required bool Function() isActive,
}) async {
  void checkActive() {
    if (!isActive()) throw const RemotePreviewException('已取消读取源码');
  }

  checkActive();
  final stat = await call('stat', {'path': remotePath});
  checkActive();
  if (stat is! Map || stat['size'] is! int || (stat['size'] as int) < 0) {
    throw const RemotePreviewException('桌面端未返回文件大小');
  }
  final size = stat['size'] as int;
  final length = size.clamp(0, limit);
  final source = Uint8List(length);
  for (var offset = 0; offset < length;) {
    checkActive();
    final wanted = (length - offset).clamp(0, _chunkBytes);
    final chunk = await call('readFileRange', {
      'path': remotePath,
      'offset': offset,
      'length': wanted,
    });
    checkActive();
    if (chunk is! Uint8List || chunk.isEmpty || chunk.length > wanted) {
      throw const RemotePreviewException('桌面端未返回完整的源码数据');
    }
    source.setRange(offset, offset + chunk.length, chunk);
    offset += chunk.length;
  }
  var end = source.length;
  if (size > length && end > 0) {
    var lead = end - 1;
    while (lead > 0 && source[lead] & 0xc0 == 0x80) {
      lead--;
    }
    final first = source[lead];
    final width = first < 0xc0
        ? 1
        : first < 0xe0
        ? 2
        : first < 0xf0
        ? 3
        : 4;
    if (end - lead < width) end = lead;
  }
  return (
    text: utf8.decode(
      Uint8List.sublistView(source, 0, end),
      allowMalformed: true,
    ),
    truncated: size > length,
  );
}

/// Bound layout cost even when the user requests megabytes of source text.
List<String> paginatePreviewSource(String text, {int pageSize = 32 * 1024}) {
  assert(pageSize >= 2);
  final pages = <String>[];
  for (var start = 0; start < text.length;) {
    var end = (start + pageSize).clamp(0, text.length);
    if (end < text.length) {
      final newline = text.lastIndexOf('\n', end - 1);
      if (newline > start + pageSize ~/ 2) {
        end = newline + 1;
      } else if (text.codeUnitAt(end) & 0xfc00 == 0xdc00) {
        end--;
      }
    }
    pages.add(text.substring(start, end));
    start = end;
  }
  return pages;
}

const iosFilePreviewChannel = MethodChannel('zcode/file_preview');
