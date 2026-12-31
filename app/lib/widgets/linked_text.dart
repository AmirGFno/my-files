import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

/// Matches http(s):// links and bare www. links.
final RegExp _linkPattern = RegExp(r'(https?://[^\s<>"]+|www\.[^\s<>"]+)', caseSensitive: false);

/// Punctuation that usually ends a sentence, not the link.
const String _trailingPunctuation = '.,;:!?)]}';

/// Splits [text] into plain and link parts. Only called on decrypted text.
List<({String text, String? url})> splitLinks(String text) {
  final parts = <({String text, String? url})>[];
  var cursor = 0;
  for (final match in _linkPattern.allMatches(text)) {
    var raw = match.group(0)!;
    // Keep trailing punctuation out of the link.
    while (raw.isNotEmpty && _trailingPunctuation.contains(raw[raw.length - 1])) {
      raw = raw.substring(0, raw.length - 1);
    }
    if (raw.isEmpty) continue;
    if (match.start > cursor) {
      parts.add((text: text.substring(cursor, match.start), url: null));
    }
    parts.add((text: raw, url: raw.toLowerCase().startsWith('www.') ? 'https://$raw' : raw));
    cursor = match.start + raw.length;
  }
  if (cursor < text.length) {
    parts.add((text: text.substring(cursor), url: null));
  }
  return parts;
}

/// Opens an http or https URL in the system browser. Anything else is ignored.
Future<void> openExternalLink(String url) async {
  final uri = Uri.tryParse(url);
  if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) return;
  await launchUrl(uri, mode: LaunchMode.externalApplication);
}

/// Text with clickable links. Create it only after decryption.
class LinkedText extends StatefulWidget {
  const LinkedText({super.key, required this.text, this.style, required this.linkColor});

  final String text;
  final TextStyle? style;
  final Color linkColor;

  @override
  State<LinkedText> createState() => _LinkedTextState();
}

class _LinkedTextState extends State<LinkedText> {
  final List<TapGestureRecognizer> _recognizers = [];

  @override
  void dispose() {
    for (final r in _recognizers) {
      r.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    for (final r in _recognizers) {
      r.dispose();
    }
    _recognizers.clear();

    final spans = <InlineSpan>[];
    for (final part in splitLinks(widget.text)) {
      final url = part.url;
      if (url == null) {
        spans.add(TextSpan(text: part.text));
      } else {
        final recognizer = TapGestureRecognizer()..onTap = () => openExternalLink(url);
        _recognizers.add(recognizer);
        spans.add(TextSpan(
          text: part.text,
          recognizer: recognizer,
          style: TextStyle(color: widget.linkColor, decoration: TextDecoration.underline),
        ));
      }
    }
    return Text.rich(TextSpan(style: widget.style, children: spans));
  }
}
