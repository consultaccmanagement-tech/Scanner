import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

class DateStampSpec {
  DateTime date = DateTime.now();
  String topWords = 'RECEIVED';
  Color ink = inkColors['Blue']!;
  String size = 'Medium';
  bool border = true;
  bool rubber = true;
  String bottomWords = '';
}

const inkColors = {
  'Blue': Color(0xFF1F3FB0),
  'Black': Color(0xFF1A1A1A),
  'Red': Color(0xFFC0201F),
};

const topWordChoices = [
  'RECEIVED',
  'PAID',
  'CERTIFIED TRUE COPY',
  'APPROVED',
  'FILED',
  'ENTERED',
  'COPY',
  '(none)',
];

/// Width of the stamp as a share of the page width.
double stampWidthShare(String size) => switch (size) {
      'Small' => 0.20,
      'Large' => 0.36,
      _ => 0.27,
    };

/// Draws the date stamp into a picture with a transparent background.
Future<ui.Image> renderDateStamp(DateStampSpec s) async {
  const w = 900.0;
  final hasTop = s.topWords.isNotEmpty && s.topWords != '(none)';
  final hasBottom = s.bottomWords.trim().isNotEmpty;
  final h = 190.0 + (hasTop ? 150 : 0) + (hasBottom ? 110 : 0);
  final rec = ui.PictureRecorder();
  final c = Canvas(rec, Rect.fromLTWH(0, 0, w, h));
  final ink = s.ink;

  void text(String t, double y, double maxSize, {FontWeight weight = FontWeight.w900, double spacing = 6}) {
    var size = maxSize;
    late TextPainter tp;
    while (true) {
      tp = TextPainter(
        text: TextSpan(
            text: t,
            style: TextStyle(
                color: ink, fontSize: size, fontWeight: weight, letterSpacing: spacing, fontFamily: 'monospace')),
        textDirection: ui.TextDirection.ltr,
      )..layout();
      if (tp.width <= w - 80 || size < 20) break;
      size -= 4;
    }
    tp.paint(c, Offset((w - tp.width) / 2, y + (maxSize - tp.height) / 2 + 6));
  }

  var y = 30.0;
  if (hasTop) {
    text(s.topWords.toUpperCase(), y, 110);
    y += 150;
  }
  text(DateFormat('dd MMM yyyy').format(s.date).toUpperCase(), y, 140, spacing: 10);
  y += 170;
  if (hasBottom) {
    text(s.bottomWords.toUpperCase(), y - 10, 80, weight: FontWeight.w700, spacing: 3);
  }

  if (s.border) {
    final p = Paint()
      ..color = ink
      ..style = PaintingStyle.stroke
      ..strokeWidth = 14;
    c.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(10, 10, w - 20, h - 20), const Radius.circular(36)), p);
    p.strokeWidth = 5;
    c.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(30, 30, w - 60, h - 60), const Radius.circular(24)), p);
  }

  if (s.rubber) {
    // Punch small random gaps in the ink so it looks like a real rubber stamp.
    final rnd = math.Random(s.date.day * 31 + s.topWords.length);
    final clear = Paint()..blendMode = BlendMode.dstOut;
    for (var i = 0; i < 1400; i++) {
      final r = rnd.nextDouble() * 3.2 + 0.6;
      clear.color = Color.fromRGBO(0, 0, 0, 0.35 + rnd.nextDouble() * 0.65);
      c.drawCircle(Offset(rnd.nextDouble() * w, rnd.nextDouble() * h), r, clear);
    }
    // A few faint streaks.
    for (var i = 0; i < 6; i++) {
      clear.color = const Color.fromRGBO(0, 0, 0, 0.25);
      final x = rnd.nextDouble() * w;
      c.drawRect(Rect.fromLTWH(x, 0, 3 + rnd.nextDouble() * 6, h), clear);
    }
  }
  final pic = rec.endRecording();
  return pic.toImage(w.toInt(), h.toInt());
}

/// Dialog to set up the date stamp. Returns null if cancelled.
Future<DateStampSpec?> showDateStampDialog(BuildContext context, DateStampSpec start) {
  return showDialog<DateStampSpec>(
    context: context,
    builder: (ctx) {
      final s = start;
      final bottomCtl = TextEditingController(text: s.bottomWords);
      return StatefulBuilder(builder: (ctx, setS) {
        return AlertDialog(
          title: const Text('Date stamp'),
          content: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(DateFormat('dd MMM yyyy').format(s.date)),
                subtitle: const Text('Date (tap to change)'),
                trailing: const Icon(Icons.calendar_month),
                onTap: () async {
                  final d = await showDatePicker(
                      context: ctx, initialDate: s.date, firstDate: DateTime(2000), lastDate: DateTime(2100));
                  if (d != null) setS(() => s.date = d);
                },
              ),
              const Text('Top words'),
              Wrap(spacing: 6, children: [
                for (final t in topWordChoices)
                  ChoiceChip(label: Text(t), selected: s.topWords == t, onSelected: (_) => setS(() => s.topWords = t)),
              ]),
              const SizedBox(height: 8),
              TextField(
                controller: bottomCtl,
                decoration: const InputDecoration(labelText: 'Bottom words (optional, e.g. company name)'),
                onChanged: (v) => s.bottomWords = v,
              ),
              const SizedBox(height: 8),
              const Text('Ink'),
              Wrap(spacing: 6, children: [
                for (final e in inkColors.entries)
                  ChoiceChip(
                    avatar: CircleAvatar(backgroundColor: e.value, radius: 8),
                    label: Text(e.key),
                    selected: s.ink == e.value,
                    onSelected: (_) => setS(() => s.ink = e.value),
                  ),
              ]),
              const SizedBox(height: 8),
              const Text('Size'),
              Wrap(spacing: 6, children: [
                for (final z in ['Small', 'Medium', 'Large'])
                  ChoiceChip(label: Text(z), selected: s.size == z, onSelected: (_) => setS(() => s.size = z)),
              ]),
              SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Box border'),
                  value: s.border,
                  onChanged: (v) => setS(() => s.border = v)),
              SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Rubber-stamp look'),
                  value: s.rubber,
                  onChanged: (v) => setS(() => s.rubber = v)),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(ctx, s), child: const Text('OK, tap page to place')),
          ],
        );
      });
    },
  );
}
