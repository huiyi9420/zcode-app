// Only the bounded text returned by the existing desktop read API is usable.
// In particular, outputPath is never retained or used as another read target.
enum BashOutputState { ready, unavailable, unsupported, failed }

class BackgroundBashOutput {
  const BackgroundBashOutput(
    this.state, {
    this.text = '',
    this.truncated = false,
  });
  final BashOutputState state;
  final String text;
  final bool truncated;

  static const unavailable = BackgroundBashOutput(BashOutputState.unavailable);
  static const failed = BackgroundBashOutput(BashOutputState.failed);

  static BackgroundBashOutput fromWire(Object? body, String workId) {
    if (body is! Map || workId.isEmpty || body['workId'] != workId) {
      return unavailable;
    }
    switch (body['kind']) {
      case 'unsupported':
        return const BackgroundBashOutput(BashOutputState.unsupported);
      case 'unavailable':
        return unavailable;
      case 'read_failed':
        return failed;
      case 'output':
        final output = body['output'];
        if (output is! String) return failed;
        const limit = 8192;
        final length = output.length;
        var count = length > limit ? limit : length;
        if (count < length &&
            output.codeUnitAt(count - 1) >= 0xD800 &&
            output.codeUnitAt(count - 1) <= 0xDBFF) {
          count--;
        }
        final plain = output
            .substring(0, count)
            .replaceAll(RegExp(r'\x1b\[[0-?]*[ -/]*[@-~]'), '')
            .replaceAll(RegExp(r'[\x00-\x08\x0B-\x1F\x7F]'), '');
        return BackgroundBashOutput(
          BashOutputState.ready,
          text: plain,
          truncated: body['truncated'] == true || length > count,
        );
      default:
        return unavailable;
    }
  }
}
