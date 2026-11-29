// Opens the real home screen (in every holiday look) and the first setup, in English and French,
// and fails on any drawing error (text that doesn't fit, a crash while building, ...).
// Runs in real time (LiveTestWidgetsFlutterBinding) because the home screen starts timers
// that keep running for as long as Foyer does.
import 'dart:convert';
import 'package:flutter/material.dart' hide Text;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:leclair_home/main.dart';
import 'package:leclair_home/keep.dart';
import 'package:leclair_home/seasons.dart';

Map<String, dynamic> base(String lang, bool setupDone) => {
      'setupDone': setupDone,
      'lang': lang,
      'name': 'Leclair',
      'pinned': ['com.netflix.ninja', 'com.google.android.youtube.tv', 'com.plexapp.android'],
      'weatherCity': '',
      'keepWatching': true,
      'updatesV': 2,
      'updateUrl': '',
      'autoUpdate': false,
    };

final calls = <String>{};

/// What the TV's Watch Next list gives Keep watching (none, or ten for the scrolling test).
List<Map<String, dynamic>> shows = const [];

List<Map<String, dynamic>> tenShows() => [
      for (var i = 1; i <= 10; i++)
        {
          'id': i,
          'package': 'com.netflix.ninja',
          'app': 'Netflix',
          'title': 'Show $i',
          'season': '2',
          'episode': '$i',
          'episodeTitle': 'A rather long episode title that has to be cut off',
          'progress': i / 10,
          'engaged': 1795000000000 - i * 1000,
        }
    ];

Future<void> open(WidgetTester tester, Map<String, dynamic> settings) async {
  kChannelOverride = (ch, method, args) async {
    calls.add('$ch.$method');
    if (method == 'loadSettings') return {'json': jsonEncode(settings)};
    if (method == 'watchNext') return {'ok': true, 'items': shows};
    return null;
  };
  tester.view.physicalSize = const Size(1920, 1080);
  tester.view.devicePixelRatio = 1;
  await tester.pumpWidget(SettingsScope(settings: Settings(), child: const LauncherApp()));
  for (var i = 0; i < 20; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  LiveTestWidgetsFlutterBinding.ensureInitialized();

  // the real font, so text that wouldn't fit on the TV doesn't fit here either
  setUpAll(() async {
    final f = FontLoader('PlusJakartaSans');
    for (final w in ['ExtraLight', 'Light', 'Regular', 'Medium', 'SemiBold', 'Bold', 'ExtraBold']) {
      f.addFont(rootBundle.load('fonts/PlusJakartaSans-$w.ttf'));
    }
    await f.load();
  });

  for (final lang in ['en', 'fr']) {
    testWidgets('home screen ($lang)', (tester) async {
      await open(tester, base(lang, true));
      expect(tester.takeException(), isNull);
      expect(find.byType(LauncherApp), findsOneWidget);
    });

    testWidgets('first setup ($lang)', (tester) async {
      await open(tester, base(lang, false));
      expect(tester.takeException(), isNull);
    });

    for (final season in Season.values) {
      testWidgets('home in season ${season.name} ($lang)', (tester) async {
        kSeasonPreview.value = season;
        await open(tester, base(lang, true));
        expect(tester.takeException(), isNull);
        kSeasonPreview.value = null;
      });
    }
  }

  for (final lang in ['en', 'fr']) {
    testWidgets('Keep watching with ten shows scrolls to the last one ($lang)', (tester) async {
      shows = tenShows();
      await open(tester, base(lang, true));
      expect(tester.takeException(), isNull);
      expect(find.text('Show 1'), findsOneWidget);
      // start on the first card, then Right until the end (and a few more: it has to stop there)
      Focus.of(tester.element(find.text('Show 1'))).requestFocus();
      await tester.pump(const Duration(milliseconds: 300));
      for (var i = 0; i < 13; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
        await tester.pump(const Duration(milliseconds: 300));
      }
      expect(tester.takeException(), isNull);
      final last = find.text('Show 10');
      expect(last, findsOneWidget);
      final r = tester.getRect(last);
      final row = tester.getRect(find.descendant(of: find.byType(KeepWatchingRow), matching: find.byType(ListView)));
      expect(r.right, lessThanOrEqualTo(row.right), reason: 'the last card is inside the row, not cut off');
      expect(r.left, greaterThanOrEqualTo(row.left));
      // the focus stayed on the last card instead of jumping somewhere else
      final focused = FocusManager.instance.primaryFocus?.context;
      expect(focused, isNotNull);
      var inLast = false;
      tester.element(last).visitAncestorElements((e) {
        if (e == focused) inLast = true;
        return !inLast;
      });
      expect(inLast, isTrue, reason: 'Right on the last card stays there');
      // and Left goes back
      for (var i = 0; i < 9; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
        await tester.pump(const Duration(milliseconds: 300));
      }
      expect(tester.getRect(find.text('Show 1')).left, greaterThanOrEqualTo(row.left));
      shows = const [];
    });
  }

  test('Easter', () {
    expect(easterSunday(2026), DateTime(2026, 4, 5));
    expect(easterSunday(2027), DateTime(2027, 3, 28));
    expect(seasonFor(DateTime(2026, 3, 17)), Season.stPatricks);
    expect(seasonFor(DateTime(2026, 2, 14)), Season.valentines);
    expect(seasonFor(DateTime(2026, 12, 25)), Season.christmas);
    expect(seasonFor(DateTime(2027, 1, 2)), Season.newYear);
    expect(seasonFor(DateTime(2026, 7, 1)), Season.none);
  });
}
