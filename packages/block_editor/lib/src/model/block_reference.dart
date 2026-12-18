import 'block_node.dart';
import 'block_types.dart';

/// Hosts own platform access. Picking returns a Markdown target relative to
/// the document when possible, or null if the user cancels.
class BlockReferenceActions {
  const BlockReferenceActions({this.pick, this.open});
  final Future<String?> Function(String type)? pick;
  final Future<bool> Function(String type, String target)? open;
}

/// The portable fields shared by the editor, reference cards and Markdown.
final class BlockReference {
  const BlockReference._(this.type, this.target, this.label, this.videoId);

  static const names = {
    BlockTypes.link: 'Link',
    BlockTypes.image: 'Image',
    BlockTypes.file: 'File',
    BlockTypes.video: 'Video',
    BlockTypes.youtube: 'YouTube',
  };
  static const localTypes = {
    BlockTypes.file,
    BlockTypes.video,
    BlockTypes.image,
  };

  final String type;
  final String target;
  final String label;
  final String? videoId;

  static final _id = RegExp(r'^[a-zA-Z0-9_-]{11}$');
  static String? _youtubeId(Uri uri) {
    final parts = uri.pathSegments;
    final host = uri.host.toLowerCase();
    if (host == 'youtu.be') return parts.firstOrNull;
    if (!const {
      'www.youtube.com',
      'youtube.com',
      'music.youtube.com',
      'm.youtube.com',
      'youtube-nocookie.com',
      'www.youtube-nocookie.com',
    }.contains(host)) {
      return null;
    }
    if (uri.path == '/watch') return uri.queryParameters['v'];
    if (parts.length >= 2 &&
        const {'embed', 'live', 'shorts'}.contains(parts.first)) {
      return parts[1];
    }
    return null;
  }

  factory BlockReference.parse(String type, String input, String caption) {
    var value = input.trim();
    if (!names.containsKey(type) ||
        value.isEmpty ||
        value.startsWith('//') ||
        value.contains(RegExp(r'[\x00-\x1f\\]'))) {
      throw const FormatException('Enter a valid address.');
    }
    if (type == BlockTypes.youtube && _id.hasMatch(value)) {
      value = 'https://www.youtube.com/watch?v=$value';
    }
    if ((type == BlockTypes.link || type == BlockTypes.youtube) &&
        RegExp(
          r'^(?:www\.|(?:m\.)?youtube\.com/|youtu\.be/)',
          caseSensitive: false,
        ).hasMatch(value)) {
      value = 'https://$value';
    }
    final uri = Uri.tryParse(value);
    if (uri == null) {
      throw const FormatException('Check the address and try again.');
    }
    final web = uri.isScheme('https') || uri.isScheme('http');
    if (web) {
      if (uri.host.isEmpty ||
          uri.userInfo.isNotEmpty ||
          uri.host.contains('%') ||
          uri.host.contains(' ') ||
          uri.host.startsWith('.') ||
          (uri.hasPort && uri.port > 65535)) {
        throw const FormatException('Enter a valid web address.');
      }
    } else if (uri.isScheme('mailto') && type == BlockTypes.link) {
      if (!uri.path.contains('@')) {
        throw const FormatException('Enter a valid email address.');
      }
    } else if (type == BlockTypes.youtube) {
      throw const FormatException(
        'Enter a YouTube video URL or 11-character ID.',
      );
    } else if (uri.hasScheme ||
        uri.path.isEmpty ||
        (type != BlockTypes.file &&
            !uri.path.contains('/') &&
            !uri.path.contains('.'))) {
      throw const FormatException(
        'Use an HTTP or HTTPS address, or a file path.',
      );
    }
    final id = type == BlockTypes.youtube && web ? _youtubeId(uri) : null;
    if (type == BlockTypes.youtube && !_id.hasMatch(id ?? '')) {
      throw const FormatException(
        'Enter a YouTube video URL or 11-character ID.',
      );
    }
    final target = uri.toString().replaceAll('(', '%28').replaceAll(')', '%29');
    final label = caption.trim().replaceAll(RegExp(r'[\r\n]+'), ' ');
    final file = uri.pathSegments.lastOrNull ?? '';
    final fallback = switch (type) {
      BlockTypes.youtube => 'YouTube video',
      BlockTypes.link when web => uri.host,
      _ => file.isNotEmpty ? file : names[type]!,
    };
    return BlockReference._(
      type,
      target,
      label.isEmpty ? fallback.replaceAll(RegExp(r'[\x00-\x1f]'), ' ') : label,
      id,
    );
  }

  BlockNode toNode({String? id}) => BlockNode(
    id: id,
    type: type,
    attributes: {
      'url': target,
      if (type == BlockTypes.image)
        'alt': label
      else ...{
        'reference': true,
        'title': label,
        if (type == BlockTypes.file) 'filename': label,
        if (type == BlockTypes.link) 'displayText': label,
        if (videoId != null) 'videoId': videoId,
      },
    },
  );
}
