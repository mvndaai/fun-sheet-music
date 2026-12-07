import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:fun_sheet_music/music_kit/models/instrument_profile.dart';
import 'package:fun_sheet_music/music_kit/models/measure.dart';
import 'package:fun_sheet_music/music_kit/models/music_display_mode.dart';
import 'package:fun_sheet_music/music_kit/models/music_note.dart';
import 'package:fun_sheet_music/music_kit/models/song.dart';
import 'package:fun_sheet_music/music_kit/sheet_music_constants.dart';
import 'package:fun_sheet_music/music_kit/widgets/staff_painter.dart';
import 'package:fun_sheet_music/providers/instrument_provider.dart';
import 'package:fun_sheet_music/providers/keyboard_provider.dart';
import 'package:fun_sheet_music/providers/sound_provider.dart';
import 'package:fun_sheet_music/screens/sheet_music_screen.dart';
import 'package:fun_sheet_music/widgets/sheet_music_widget.dart';

class _DrawnLine {
  final Offset p1;
  final Offset p2;
  final double strokeWidth;

  const _DrawnLine(this.p1, this.p2, this.strokeWidth);
}

class _RecordingCanvas implements Canvas {
  final List<Rect> ovals = [];
  final List<_DrawnLine> lines = [];
  final List<Rect> rects = [];
  final List<double> rotations = [];

  @override
  void drawOval(Rect rect, Paint paint) {
    ovals.add(rect);
  }

  @override
  void drawLine(Offset p1, Offset p2, Paint paint) {
    lines.add(_DrawnLine(p1, p2, paint.strokeWidth));
  }

  @override
  void drawRect(Rect rect, Paint paint) {
    rects.add(rect);
  }

  @override
  void rotate(double radians) {
    rotations.add(radians);
  }

  @override
  void save() {}

  @override
  void restore() {}

  @override
  void translate(double dx, double dy) {}

  @override
  void drawPath(Path path, Paint paint) {}

  @override
  void drawCircle(Offset c, double radius, Paint paint) {}

  @override
  void drawParagraph(ui.Paragraph paragraph, Offset offset) {}

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

TextStyle _plainTestTextStyle({
  required double fontSize,
  required Color color,
  required FontWeight fontWeight,
}) =>
    TextStyle(
      fontSize: fontSize,
      color: color,
      fontWeight: fontWeight,
    );

void main() {
  setUpAll(() {
    GoogleFonts.config.allowRuntimeFetching = false;
    StaffPainter.defaultMusicTextStyle = _plainTestTextStyle;
    StaffPainter.defaultLabelTextStyle = _plainTestTextStyle;
  });

  tearDownAll(() {
    StaffPainter.resetTextStyles();
  });

  group('posToY', () {
    test('default (invert: false) places higher pitches at smaller y', () {
      final c4 = staffPos('C', 4);
      final c5 = staffPos('C', 5);
      expect(posToY(c5), lessThan(posToY(c4)));
      expect(posToY(0), equals(kTopMargin + kStaffH));
      expect(posToY(8), equals(kTopMargin));
      expect(posToY(4), equals(kTopMargin + kStaffH / 2));
    });

    test('invert: true places higher pitches at larger y', () {
      final c4 = staffPos('C', 4);
      final c5 = staffPos('C', 5);
      expect(posToY(c5, invert: true), greaterThan(posToY(c4, invert: true)));
    });

    test('middle staff line (pos = 4) is invariant under inversion', () {
      expect(posToY(4, invert: true), equals(posToY(4, invert: false)));
      expect(posToY(4, invert: true), equals(kTopMargin + kStaffH / 2));
    });

    test('staff bounds map E4 (pos = 0) to kTopMargin and F5 (pos = 8) to kTopMargin + kStaffH', () {
      expect(posToY(0, invert: true), equals(kTopMargin));
      expect(posToY(8, invert: true), equals(kTopMargin + kStaffH));
    });

    test('ledger lines below E4 and above F5 remain ordered outside staff bounds', () {
      expect(posToY(-2, invert: true), lessThan(posToY(0, invert: true)));
      expect(posToY(10, invert: true), greaterThan(posToY(8, invert: true)));
    });
  });

  group('StaffPainter geometry', () {
    Future<_RecordingCanvas> paintMeasure(
      WidgetTester tester,
      Measure measure, {
      required bool invertPitch,
    }) async {
      late BuildContext capturedContext;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) {
              capturedContext = context;
              return const SizedBox.shrink();
            },
          ),
        ),
      );

      final row = StaffRowData(
        measures: [measure],
        firstNoteIndex: 0,
        isFirstRow: true,
        isLastRow: true,
        measuresPerRow: 1,
      );

      final painter = StaffPainter(
        row: row,
        activeNoteIndex: -1,
        showSolfege: false,
        showLetter: true,
        labelsBelow: true,
        coloredLabels: false,
        instrument: InstrumentProfile.black,
        showNoteLabels: false,
        context: capturedContext,
        showStaffLines: true,
        showLyrics: false,
        showHighlight: false,
        invertPitch: invertPitch,
        musicTextStyle: _plainTestTextStyle,
        labelTextStyle: _plainTestTextStyle,
      );

      final canvas = _RecordingCanvas();
      painter.paint(canvas, Size(400, getRowH()));
      return canvas;
    }

    List<Offset> uniqueNoteheadCenters(_RecordingCanvas canvas) {
      final seen = <Offset>[];
      for (final rect in canvas.ovals) {
        if ((rect.width - kNRx * 2).abs() < 0.01 &&
            (rect.height - kNRy * 2).abs() < 0.01) {
          final center = rect.center;
          final alreadySeen = seen.any(
            (o) => (o.dx - center.dx).abs() < 0.5 && (o.dy - center.dy).abs() < 0.5,
          );
          if (!alreadySeen) {
            seen.add(center);
          }
        }
      }
      seen.sort((a, b) => a.dx.compareTo(b.dx));
      return seen;
    }

    List<_DrawnLine> stemLinesForNote(_RecordingCanvas canvas, Offset center) {
      return canvas.lines.where((line) {
        final isVertical = (line.p1.dx - line.p2.dx).abs() < 0.01 &&
            (line.p1.dy - line.p2.dy).abs() > kLS;
        final matchesX = (line.p1.dx - (center.dx + kNRx)).abs() < 0.01 ||
            (line.p1.dx - (center.dx - kNRx)).abs() < 0.01;
        final startsAtNote = (line.p1.dy - center.dy).abs() < 0.01;
        return isVertical && matchesX && startsAtNote && (line.strokeWidth - 1.4).abs() < 0.01;
      }).toList();
    }

    testWidgets('invertPitch: true orders low/mid/high noteheads left-to-right (increasing y) with inward stems', (tester) async {
      const measure = Measure(
        number: 1,
        notes: [
          MusicNote(step: 'C', octave: 4, duration: 1, type: 'quarter'),
          MusicNote(step: 'B', octave: 4, duration: 1, type: 'quarter'),
          MusicNote(step: 'G', octave: 5, duration: 1, type: 'quarter'),
        ],
      );

      final canvas = await paintMeasure(tester, measure, invertPitch: true);
      final centers = uniqueNoteheadCenters(canvas);
      expect(centers.length, 3);

      final c4 = centers[0];
      final b4 = centers[1];
      final g5 = centers[2];

      // Higher pitch => strictly larger y (strictly further right after quarterTurns: 3)
      expect(c4.dy, closeTo(posToY(staffPos('C', 4), invert: true), 0.01));
      expect(b4.dy, closeTo(posToY(staffPos('B', 4), invert: true), 0.01));
      expect(g5.dy, closeTo(posToY(staffPos('G', 5), invert: true), 0.01));
      expect(c4.dy, lessThan(b4.dy));
      expect(b4.dy, lessThan(g5.dy));

      const staffCenterY = kTopMargin + kStaffH / 2;

      // Low note C4 stem extends toward +y (inward toward staff center)
      final c4Stems = stemLinesForNote(canvas, c4);
      expect(c4Stems, hasLength(1));
      expect(c4Stems.first.p2.dy, greaterThan(c4.dy));
      expect((c4Stems.first.p2.dy - staffCenterY).abs(), lessThan((c4.dy - staffCenterY).abs()));

      // High note G5 stem extends toward -y (inward toward staff center)
      final g5Stems = stemLinesForNote(canvas, g5);
      expect(g5Stems, hasLength(1));
      expect(g5Stems.first.p2.dy, lessThan(g5.dy));
      expect((g5Stems.first.p2.dy - staffCenterY).abs(), lessThan((g5.dy - staffCenterY).abs()));

      // Notehead oval tilt is mirrored (+0.20)
      expect(canvas.rotations, contains(closeTo(0.20, 0.001)));
    });

    testWidgets('invertPitch: false retains standard pitch ordering and stem directions', (tester) async {
      const measure = Measure(
        number: 1,
        notes: [
          MusicNote(step: 'C', octave: 4, duration: 1, type: 'quarter'),
          MusicNote(step: 'B', octave: 4, duration: 1, type: 'quarter'),
          MusicNote(step: 'G', octave: 5, duration: 1, type: 'quarter'),
        ],
      );

      final canvas = await paintMeasure(tester, measure, invertPitch: false);
      final centers = uniqueNoteheadCenters(canvas);
      expect(centers.length, 3);

      final c4 = centers[0];
      final b4 = centers[1];
      final g5 = centers[2];

      // Standard sheet music: higher pitch => strictly smaller y
      expect(c4.dy, greaterThan(b4.dy));
      expect(b4.dy, greaterThan(g5.dy));

      // Low note C4 stem extends upward (-y); high note G5 stem extends downward (+y)
      final c4Stems = stemLinesForNote(canvas, c4);
      expect(c4Stems, hasLength(1));
      expect(c4Stems.first.p2.dy, lessThan(c4.dy));

      final g5Stems = stemLinesForNote(canvas, g5);
      expect(g5Stems, hasLength(1));
      expect(g5Stems.first.p2.dy, greaterThan(g5.dy));

      expect(canvas.rotations, contains(closeTo(-0.20, 0.001)));
    });

    testWidgets('beamed eighth notes in invertPitch mode connect stems cleanly and slant left-to-right', (tester) async {
      const measure = Measure(
        number: 1,
        notes: [
          MusicNote(step: 'C', octave: 4, duration: 0.5, type: 'eighth', beam: 'begin'),
          MusicNote(step: 'G', octave: 4, duration: 0.5, type: 'eighth', beam: 'end'),
          MusicNote(step: 'D', octave: 5, duration: 0.5, type: 'eighth', beam: 'begin'),
          MusicNote(step: 'A', octave: 5, duration: 0.5, type: 'eighth', beam: 'end'),
        ],
      );

      final canvas = await paintMeasure(tester, measure, invertPitch: true);
      final centers = uniqueNoteheadCenters(canvas);
      expect(centers.length, 4);

      // Ascending pitches have strictly increasing y
      for (int i = 0; i < centers.length - 1; i++) {
        expect(centers[i].dy, lessThan(centers[i + 1].dy));
      }

      // Beams have strokeWidth == 3.5
      final beams = canvas.lines
          .where((l) => (l.strokeWidth - 3.5).abs() < 0.01)
          .toList()
        ..sort((a, b) => a.p1.dx.compareTo(b.p1.dx));
      expect(beams, hasLength(2));

      // Low ascending beam (C4 -> G4): stems extend in +y and beam slopes toward +y
      final lowBeam = beams[0];
      final c4Stem = stemLinesForNote(canvas, centers[0]).single;
      final g4Stem = stemLinesForNote(canvas, centers[1]).single;
      expect(c4Stem.p2.dy, greaterThan(centers[0].dy));
      expect(g4Stem.p2.dy, greaterThan(centers[1].dy));
      expect(lowBeam.p1.dx, closeTo(c4Stem.p2.dx, 0.01));
      expect(lowBeam.p1.dy, closeTo(c4Stem.p2.dy, 0.01));
      expect(lowBeam.p2.dx, closeTo(g4Stem.p2.dx, 0.01));
      expect(lowBeam.p2.dy, closeTo(g4Stem.p2.dy, 0.01));
      expect(lowBeam.p2.dy, greaterThan(lowBeam.p1.dy));

      // High ascending beam (D5 -> A5): stems extend in -y and beam slopes toward +y
      final highBeam = beams[1];
      final d5Stem = stemLinesForNote(canvas, centers[2]).single;
      final a5Stem = stemLinesForNote(canvas, centers[3]).single;
      expect(d5Stem.p2.dy, lessThan(centers[2].dy));
      expect(a5Stem.p2.dy, lessThan(centers[3].dy));
      expect(highBeam.p1.dx, closeTo(d5Stem.p2.dx, 0.01));
      expect(highBeam.p1.dy, closeTo(d5Stem.p2.dy, 0.01));
      expect(highBeam.p2.dx, closeTo(a5Stem.p2.dx, 0.01));
      expect(highBeam.p2.dy, closeTo(a5Stem.p2.dy, 0.01));
      expect(highBeam.p2.dy, greaterThan(highBeam.p1.dy));
    });

    testWidgets('whole and half rests align symmetrically between B4 and D5 staff lines when inverted', (tester) async {
      const measure = Measure(
        number: 1,
        notes: [
          MusicNote(step: 'C', octave: 4, duration: 4, type: 'whole', isRest: true),
          MusicNote(step: 'C', octave: 4, duration: 2, type: 'half', isRest: true),
        ],
      );

      final canvas = await paintMeasure(tester, measure, invertPitch: true);
      expect(canvas.rects, hasLength(2));

      final wholeRect = canvas.rects[0];
      final halfRect = canvas.rects[1];

      // Inverted: B4 (pos 4) is at kTopMargin + 2*kLS, D5 (pos 6) is at kTopMargin + 3*kLS.
      // Whole rest hangs inward from D5 toward B4; half rest sits inward on B4 toward D5.
      expect(wholeRect.bottom, closeTo(posToY(6, invert: true), 0.01));
      expect(wholeRect.top, greaterThan(posToY(4, invert: true)));
      expect(halfRect.top, closeTo(posToY(4, invert: true), 0.01));
      expect(halfRect.bottom, lessThan(posToY(6, invert: true)));
    });

    testWidgets('shouldRepaint returns true when invertPitch changes', (tester) async {
      late BuildContext capturedContext;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) {
              capturedContext = context;
              return const SizedBox.shrink();
            },
          ),
        ),
      );

      const row = StaffRowData(
        measures: [],
        firstNoteIndex: 0,
        isFirstRow: true,
        isLastRow: true,
        measuresPerRow: 1,
      );

      final normal = StaffPainter(
        row: row,
        activeNoteIndex: 0,
        showSolfege: false,
        showLetter: true,
        labelsBelow: true,
        coloredLabels: false,
        instrument: InstrumentProfile.black,
        showNoteLabels: true,
        context: capturedContext,
        invertPitch: false,
      );

      final inverted = StaffPainter(
        row: row,
        activeNoteIndex: 0,
        showSolfege: false,
        showLetter: true,
        labelsBelow: true,
        coloredLabels: false,
        instrument: InstrumentProfile.black,
        showNoteLabels: true,
        context: capturedContext,
        invertPitch: true,
      );

      expect(inverted.shouldRepaint(normal), isTrue);
      expect(inverted.shouldRepaint(inverted), isFalse);
    });
  });

  group('SheetMusicScreen display mode configuration', () {
    const audioChannel = MethodChannel('xyz.luan/audioplayers');
    const audioGlobalChannel = MethodChannel('xyz.luan/audioplayers.global');
    const recordChannel = MethodChannel('com.llfbandit.record/messages');

    late InstrumentProvider instrumentProvider;
    late KeyboardProvider keyboardProvider;
    late SoundProvider soundProvider;
    late List<MethodChannel> dynamicChannels;

    final testSong = Song(
      id: 'test-song-game-layout',
      title: 'Test Song',
      createdAt: DateTime(2026, 1, 1),
      measures: const [
        Measure(
          number: 1,
          notes: [
            MusicNote(step: 'C', octave: 4, duration: 1, type: 'quarter'),
            MusicNote(step: 'E', octave: 4, duration: 1, type: 'quarter'),
            MusicNote(step: 'G', octave: 4, duration: 1, type: 'quarter'),
            MusicNote(step: 'C', octave: 5, duration: 1, type: 'quarter'),
          ],
        ),
      ],
    );

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      dynamicChannels = [];
      final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

      messenger.setMockMethodCallHandler(audioGlobalChannel, (call) async => null);
      messenger.setMockMethodCallHandler(audioChannel, (call) async {
        final args = call.arguments;
        if (args is Map && args['playerId'] is String) {
          final eventChannel = MethodChannel('xyz.luan/audioplayers/events/${args['playerId']}');
          dynamicChannels.add(eventChannel);
          messenger.setMockMethodCallHandler(eventChannel, (eventCall) async => null);
        }
        return null;
      });
      messenger.setMockMethodCallHandler(recordChannel, (call) async {
        final args = call.arguments;
        if (args is Map && args['recorderId'] is String) {
          final id = args['recorderId'] as String;
          for (final name in [
            'com.llfbandit.record/events/$id',
            'com.llfbandit.record/eventsRecord/$id',
          ]) {
            final eventChannel = MethodChannel(name);
            dynamicChannels.add(eventChannel);
            messenger.setMockMethodCallHandler(eventChannel, (eventCall) async => null);
          }
        }
        return null;
      });

      instrumentProvider = InstrumentProvider();
      keyboardProvider = KeyboardProvider();
      soundProvider = SoundProvider();
      await instrumentProvider.load();
      await keyboardProvider.load();
      await soundProvider.load();
    });

    tearDown(() {
      final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(audioGlobalChannel, null);
      messenger.setMockMethodCallHandler(audioChannel, null);
      messenger.setMockMethodCallHandler(recordChannel, null);
      for (final ch in dynamicChannels) {
        messenger.setMockMethodCallHandler(ch, null);
      }
    });

    Widget buildScreen() {
      return MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: instrumentProvider),
          ChangeNotifierProvider.value(value: keyboardProvider),
          ChangeNotifierProvider.value(value: soundProvider),
        ],
        child: MaterialApp(
          home: SheetMusicScreen(song: testSong),
        ),
      );
    }

    testWidgets('game mode configures SheetMusicWidget and StaffPainter with invertPitch: true inside RotatedBox(quarterTurns: 3)', (tester) async {
      await instrumentProvider.setDisplayMode(MusicDisplayMode.game);
      await tester.pumpWidget(buildScreen());
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump();

      final sheetMusicFinder = find.byType(SheetMusicWidget);
      expect(sheetMusicFinder, findsOneWidget);

      final sheetWidget = tester.widget<SheetMusicWidget>(sheetMusicFinder);
      expect(sheetWidget.invertPitch, isTrue);
      expect(sheetWidget.labelRotation, closeTo(math.pi / 2, 0.0001));

      final rotatedBoxFinder = find.ancestor(
        of: sheetMusicFinder,
        matching: find.byWidgetPredicate(
          (w) => w is RotatedBox && w.quarterTurns == 3,
        ),
      );
      expect(rotatedBoxFinder, findsOneWidget);

      final staffPainters = tester
          .widgetList<CustomPaint>(find.byType(CustomPaint))
          .map((cp) => cp.painter)
          .whereType<StaffPainter>()
          .toList();
      expect(staffPainters, isNotEmpty);
      for (final painter in staffPainters) {
        expect(painter.invertPitch, isTrue);
        expect(painter.labelRotation, closeTo(math.pi / 2, 0.0001));
      }
    });

    testWidgets('sheetMusic mode keeps invertPitch: false on SheetMusicWidget and StaffPainter', (tester) async {
      await instrumentProvider.setDisplayMode(MusicDisplayMode.sheetMusic);
      await tester.pumpWidget(buildScreen());
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump();

      final sheetMusicFinder = find.byType(SheetMusicWidget);
      expect(sheetMusicFinder, findsOneWidget);

      final sheetWidget = tester.widget<SheetMusicWidget>(sheetMusicFinder);
      expect(sheetWidget.invertPitch, isFalse);
      expect(sheetWidget.labelRotation, equals(0));

      final staffPainters = tester
          .widgetList<CustomPaint>(find.byType(CustomPaint))
          .map((cp) => cp.painter)
          .whereType<StaffPainter>()
          .toList();
      expect(staffPainters, isNotEmpty);
      for (final painter in staffPainters) {
        expect(painter.invertPitch, isFalse);
        expect(painter.labelRotation, equals(0));
      }
    });
  });
}
