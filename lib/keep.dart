// Keep watching and people (ideas from couch-tv, github.com/Seagey/couch-tv, MIT).
//
// Keep watching: the shows you're part way through, from Android's own Watch Next list
// (what Netflix, Disney+, Prime, YouTube and the rest keep for the TV), with how far in
// you are. OK opens the show right where you were.
//
// People: each person who watches this TV has their own apps and teams. The names sit
// at the top left of the home screen; pick one to switch.
import 'dart:async';
import 'dart:typed_data';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart' hide Text;
import 'package:flutter/rendering.dart' show RenderAbstractViewport;
import 'package:flutter/services.dart' show KeyUpEvent, LogicalKeyboardKey;
import 'i18n.dart';
import 'main.dart';
import 'screens.dart';
import 'plex.dart';
import 'games.dart';

class KeepItem {
  KeepItem(this.id, this.package, this.app, this.title, this.subtitle, this.progress, this.image,
      {this.imageUrl = '', this.plex, this.at = 0, this.game});
  final int id; // Watch Next row (-1 for Plex)
  final String package;
  final String app;
  final String title;
  final String subtitle;
  final double? progress;
  final Uint8List? image;
  final String imageUrl; // Plex artwork, loaded from your server
  final PlexItem? plex;
  final int at; // last watched, ms since 1970
  final Game? game; // a game you were playing

  /// What "Hide this show" remembers.
  String get hideKey => '$package|${title.toLowerCase()}';

  KeepItem _withImage(Uint8List? img) => KeepItem(id, package, app, title, subtitle, progress, img,
      imageUrl: imageUrl, plex: plex, at: at, game: game);

  /// Everything the card shows, to tell whether anything changed since the last look.
  String get _sig => '$id|$package|$title|$subtitle|${progress?.toStringAsFixed(3)}|$at|$imageUrl|${image?.length}';
}

/// How many cards Keep watching holds (it scrolls past the ones that fit).
const int kKeepMax = 10;

/// The Keep watching cards, refreshed while the home screen is open.
final ValueNotifier<List<KeepItem>> kKeep = ValueNotifier(const []);
DateTime _keepAt = DateTime(2000);

/// Fills Keep watching from two places: your Plex server's Continue Watching (Plex doesn't
/// share it with the TV), and the TV's Watch Next list for every other app. Newest first.
Future<void> refreshKeepWatching({bool force = false}) async {
  if (!force && DateTime.now().difference(_keepAt) < const Duration(seconds: 45)) return;
  _keepAt = DateTime.now();
  final ctx = kNavKey.currentContext;
  final s = ctx == null ? null : SettingsScope.read(ctx);
  final results = await Future.wait([
    _fromGames(s),
    _fromPlex(s),
    _fromTv(skipPlex: s != null && s.plexUrl.isNotEmpty && s.plexToken.isNotEmpty),
  ]);
  final hiddenShows = s?.keepHidden.toSet() ?? const <String>{};
  final hiddenApps = s?.keepHiddenApps.toSet() ?? const <String>{};
  final all = [...results[0], ...results[1], ...results[2]]
      .where((x) => !hiddenApps.contains(x.package) && !hiddenShows.contains(x.hideKey))
      .toList()
    ..sort((a, b) => b.at.compareTo(a.at));
  // the same picture as last time keeps the very same bytes, so it isn't drawn again
  final old = {for (final k in kKeep.value) k.hideKey: k};
  final next = [
    for (final k in all.take(kKeepMax))
      if (old[k.hideKey]?.image case final was? when k.image != null && listEquals(was, k.image))
        k._withImage(was)
      else
        k
  ];
  // nothing changed: leave the row alone (no redraw, no reloading pictures)
  if (next.length == kKeep.value.length &&
      [for (var i = 0; i < next.length; i++) next[i]._sig == kKeep.value[i]._sig].every((x) => x)) {
    return;
  }
  kKeep.value = next;
}

/// The game you played last (in the past two weeks), as a "keep playing" card.
Future<List<KeepItem>> _fromGames(Settings? s) async {
  if (s == null || s.gamesPlayed.isEmpty || kGames.value.isEmpty) return const [];
  final cutoff = DateTime.now().subtract(const Duration(days: 14)).millisecondsSinceEpoch;
  Game? best;
  var at = 0;
  for (final g in kGames.value) {
    final t = s.gamesPlayed[g.path] ?? 0;
    if (t > at && t > cutoff) {
      best = g;
      at = t;
    }
  }
  if (best == null) return const [];
  final cover = await coverFor(best);
  return [KeepItem(-3, kGamesTile, best.system.short, best.name, 'Keep playing', null, cover, at: at, game: best)];
}

Future<List<KeepItem>> _fromPlex(Settings? s) async {
  if (s == null || s.plexUrl.isEmpty || s.plexToken.isEmpty) return const [];
  try {
    final items = await PlexApi(s.clientId)
        .onDeck(PlexServer(s.plexName, s.plexUrl, s.plexToken), max: kKeepMax)
        .timeout(const Duration(seconds: 12));
    return [
      for (final it in items)
        KeepItem(-1, kPlexPackage, 'Plex', it.title, it.subtitle, it.progress, null,
            imageUrl: it.imageUrl, plex: it, at: it.viewedAt * 1000),
    ];
  } catch (_) {
    return const [];
  }
}

Future<List<KeepItem>> _fromTv({bool skipPlex = false}) async {
  try {
    final r = await kChannel.invokeMapMethod<String, dynamic>(
        'watchNext', {'max': kKeepMax, 'skip': skipPlex ? const [kPlexPackage] : const <String>[]});
    if (r?['ok'] != true) return const [];
    final out = <KeepItem>[];
    for (final x in (r?['items'] as List? ?? const [])) {
      if (x is! Map) continue;
      final season = '${x['season'] ?? ''}'.trim();
      final ep = '${x['episode'] ?? ''}'.trim();
      final epTitle = '${x['episodeTitle'] ?? ''}'.trim();
      var sub = '';
      if (season.isNotEmpty && ep.isNotEmpty) {
        sub = 'S$season E$ep';
      } else if (ep.isNotEmpty) {
        sub = 'Episode $ep';
      }
      if (epTitle.isNotEmpty && epTitle != '${x['title']}') sub = sub.isEmpty ? epTitle : '$sub · $epTitle';
      final img = x['image'];
      out.add(KeepItem(
        (x['id'] as num?)?.toInt() ?? -1,
        '${x['package']}',
        '${x['app']}',
        '${x['title']}',
        sub,
        (x['progress'] as num?)?.toDouble(),
        img is Uint8List ? img : null,
        at: (x['engaged'] as num?)?.toInt() ?? 0,
      ));
    }
    return out;
  } catch (_) {
    return const [];
  }
}

Future<void> openKeepItem(KeepItem k) async {
  final g = k.game;
  final ctx = kNavKey.currentContext;
  if (g != null) {
    if (ctx != null) await playGame(ctx, g);
    return;
  }
  final p = k.plex;
  if (p != null) {
    // the episode or movie's own page in Plex; the Plex app if that doesn't open
    final link = p.type == 'season' ? p.showLink : p.plexLink;
    var ok = false;
    if (link.isNotEmpty) {
      try {
        ok = (await kChannel.invokeMethod<bool>('openLink', {'url': link, 'package': kPlexPackage})) ?? false;
      } catch (_) {}
    }
    if (!ok) await launchPackage(kPlexPackage);
    return;
  }
  try {
    await kChannel.invokeMethod<bool>('openWatchNext', {'id': k.id});
  } catch (_) {}
}

/// "Keep watching" and a row of up to [kKeepMax] cards that scrolls sideways: the song that's
/// playing first, then the shows, newest first. Shows nothing when there's nothing to show.
/// Only the cards on screen (and the next one) are built, so ten cost the same as three.
class KeepWatchingRow extends StatefulWidget {
  const KeepWatchingRow({super.key, required this.onOpen, this.width = 1500});
  final ValueChanged<KeepItem> onOpen;

  /// The width of the app tray below, so the row starts and ends where the tray does.
  final double width;

  /// True when there's anything to show (a song playing, or a show to pick up).
  static bool get hasAny => kKeep.value.isNotEmpty || kNow.value != null;

  @override
  State<KeepWatchingRow> createState() => _KeepWatchingRowState();
}

class _KeepWatchingRowState extends State<KeepWatchingRow> {
  final ScrollController _sc = ScrollController();

  /// The soft fade at the right edge (and at the left once it has scrolled).
  static const double _fade = 120;
  static const double _gap = 22;

  /// Tall enough for a card with a subtitle and a progress bar; the focus glow and shadow
  /// spill over the top and bottom (only the sides are cut off).
  static const double _height = 150;

  @override
  void dispose() {
    _sc.dispose();
    super.dispose();
  }

  /// Slides the row just enough for the card that got the focus to be fully in view,
  /// clear of the fade. The first cards never move the row.
  void _reveal(BuildContext card) {
    final ro = card.findRenderObject();
    if (ro == null || !_sc.hasClients) return;
    final vp = RenderAbstractViewport.maybeOf(ro);
    if (vp == null) return;
    final p = _sc.position;
    final atStart = vp.getOffsetToReveal(ro, 0).offset;
    final atEnd = vp.getOffsetToReveal(ro, 1).offset + _fade;
    double? to;
    if (p.pixels > atStart + 0.5) {
      to = atStart > 0 ? atStart - _fade / 2 : 0;
    } else if (p.pixels < atEnd - 0.5) {
      to = atEnd;
    }
    if (to == null) return;
    to = to.clamp(0.0, p.maxScrollExtent);
    if ((to - p.pixels).abs() < 1) return;
    if (SettingsScope.read(context).perfMode) {
      _sc.jumpTo(to);
    } else {
      _sc.animateTo(to, duration: const Duration(milliseconds: 220), curve: Curves.easeOutCubic);
    }
  }

  Widget _item(Widget child, {required bool last}) => Builder(
        builder: (ctx) => Focus(
          canRequestFocus: false,
          skipTraversal: true,
          onFocusChange: (f) {
            if (f) _reveal(ctx);
          },
          // the last card: Right stops here, it doesn't jump somewhere else on the screen
          onKeyEvent: last
              ? (_, e) => e is! KeyUpEvent && e.logicalKey == LogicalKeyboardKey.arrowRight
                  ? KeyEventResult.handled
                  : KeyEventResult.ignored
              : null,
          child: Align(alignment: Alignment.centerLeft, child: child),
        ),
      );

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: Listenable.merge([kKeep, kNow]),
        builder: (_, __) {
          final items = kKeep.value;
          final song = kNow.value;
          if (items.isEmpty && song == null) return const SizedBox.shrink();
          final shown = items.take(kKeepMax).toList();
          final n = shown.length + (song == null ? 0 : 1);
          return FocusTraversalGroup(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
              Padding(
                padding: const EdgeInsets.only(left: 6, bottom: 14),
                child: Text(items.isEmpty ? 'Now playing' : 'Keep watching',
                    style: const TextStyle(
                        fontSize: 28,
                        fontWeight: FontWeight.w600,
                        shadows: [Shadow(color: Color(0x99000000), blurRadius: 16)])),
              ),
              SizedBox(
                width: widget.width,
                height: _height,
                child: ClipRect(
                  clipper: const _SidesOnly(),
                  child: AnimatedBuilder(
                    animation: _sc,
                    builder: (_, list) {
                      final more = _sc.hasClients && _sc.position.hasContentDimensions && _sc.position.maxScrollExtent > 0;
                      final scrolled = more && _sc.offset > 1;
                      final atEnd = !more || _sc.offset >= _sc.position.maxScrollExtent - 1;
                      if (!more) return list!;
                      final f = _fade / widget.width;
                      return ShaderMask(
                        blendMode: BlendMode.dstIn,
                        shaderCallback: (r) => LinearGradient(
                          colors: [
                            scrolled ? Colors.transparent : Colors.white,
                            Colors.white,
                            Colors.white,
                            atEnd ? Colors.white : Colors.transparent,
                          ],
                          stops: [0, scrolled ? f / 2 : 0, 1 - f, 1],
                        ).createShader(r),
                        child: list,
                      );
                    },
                    child: ListView.builder(
                      controller: _sc,
                      scrollDirection: Axis.horizontal,
                      clipBehavior: Clip.none,
                      // the next card is always built, so Right always has somewhere to go
                      cacheExtent: 600,
                      padding: const EdgeInsets.only(right: _fade),
                      itemCount: n,
                      itemBuilder: (ctx, i) {
                        final last = i == n - 1;
                        final gap = EdgeInsets.only(right: last ? 0 : _gap);
                        if (song != null && i == 0) {
                          return _item(Padding(padding: gap, child: _NowCard(song: song)), last: last);
                        }
                        final k = shown[i - (song == null ? 0 : 1)];
                        return _item(
                            Padding(
                              padding: gap,
                              child: _KeepCard(
                                  item: k, onOpen: () => widget.onOpen(k), onHold: () => _hideMenu(context, k)),
                            ),
                            last: last);
                      },
                    ),
                  ),
                ),
              ),
            ]),
          );
        },
      );
}

/// Cuts off what has scrolled past the left or right edge, but not the glow above and below.
class _SidesOnly extends CustomClipper<Rect> {
  const _SidesOnly();
  @override
  Rect getClip(Size size) => Rect.fromLTRB(0, -80, size.width, size.height + 80);
  @override
  bool shouldReclip(_SidesOnly oldClipper) => false;
}

void _hideMenu(BuildContext context, KeepItem k) {
  final s = SettingsScope.read(context);
  showMenu2(context, k.title, [
    MenuChoice('Hide this show', () {
      s.change(() => s.keepHidden = [...s.keepHidden, k.hideKey]);
      kKeep.value = kKeep.value.where((x) => x.hideKey != k.hideKey).toList();
    }),
    MenuChoice('Hide everything from ${k.app}', () {
      s.change(() => s.keepHiddenApps = [...s.keepHiddenApps, k.package]);
      kKeep.value = kKeep.value.where((x) => x.package != k.package).toList();
    }),
    MenuChoice('Settings → Home screen → Keep watching brings them back.', null),
    MenuChoice('Cancel', () {}),
  ]);
}

class _KeepCard extends StatelessWidget {
  const _KeepCard({required this.item, required this.onOpen, required this.onHold});
  final KeepItem item;
  final VoidCallback onOpen;
  final VoidCallback onHold;

  @override
  Widget build(BuildContext context) => FocusButton(
        onSelect: onOpen,
        onLongPress: onHold,
        scale: 1.04,
        builder: (_, f) => AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          width: 430,
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(26),
            color: f ? Colors.white.withAlpha(60) : Colors.black.withAlpha(90),
            border: Border.all(color: Colors.white.withAlpha(f ? 230 : 50), width: f ? 3 : 1.5),
            boxShadow: f ? const [BoxShadow(color: Color(0x66000000), blurRadius: 30, offset: Offset(0, 10))] : null,
          ),
          child: Row(children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(14),
              child: SizedBox(
                width: 150,
                height: 84,
                child: item.image != null
                    ? Image.memory(item.image!, fit: BoxFit.cover, cacheWidth: 300, gaplessPlayback: true)
                    : item.imageUrl.isNotEmpty
                    ? Image.network(item.imageUrl,
                        fit: BoxFit.cover,
                        cacheWidth: 300,
                        gaplessPlayback: true,
                        errorBuilder: (_, __, ___) => ColoredBox(color: Colors.white.withAlpha(30)))
                    : ColoredBox(
                        color: Colors.white.withAlpha(30),
                        child: const Icon(Icons.play_arrow_rounded, size: 48, color: Colors.white70)),
              ),
            ),
            const SizedBox(width: 18),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(item.app.toUpperCase(),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 17, letterSpacing: 1.2, color: Colors.white60)),
                const SizedBox(height: 4),
                Text(item.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 27, fontWeight: FontWeight.w700)),
                if (item.subtitle.isNotEmpty)
                  Text(item.subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 20, color: Colors.white70)),
                if (item.progress != null) ...[
                  const SizedBox(height: 10),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(3),
                    child: LinearProgressIndicator(
                      value: item.progress,
                      minHeight: 5,
                      backgroundColor: Colors.white.withAlpha(50),
                      valueColor: const AlwaysStoppedAnimation(Colors.white),
                    ),
                  ),
                ],
              ]),
            ),
          ]),
        ),
      );
}

// ───────────────────────── who's watching ─────────────────────────

/// "Matthew | Sarah" under the greeting on the home screen. Only shown with two or more people.
class ProfilePills extends StatelessWidget {
  const ProfilePills({super.key});

  @override
  Widget build(BuildContext context) {
    final s = SettingsScope.of(context);
    if (s.profiles.length < 2) return const SizedBox.shrink();
    return FocusTraversalGroup(
      child: Glass(
        radius: 40,
        padding: const EdgeInsets.all(6),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          for (var i = 0; i < s.profiles.length; i++)
            FocusButton(
              scale: 1.0,
              onSelect: () => s.switchProfile(i),
              builder: (_, f) {
                final on = i == s.activeProfile;
                return AnimatedContainer(
                  duration: const Duration(milliseconds: 160),
                  padding: const EdgeInsets.symmetric(horizontal: 26, vertical: 12),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(34),
                    color: f ? Colors.white : (on ? Colors.white.withAlpha(215) : Colors.transparent),
                    border: f ? Border.all(color: Colors.white, width: 3) : null,
                  ),
                  child: Text(s.profiles[i].name,
                      style: TextStyle(
                          fontSize: 26,
                          fontWeight: on || f ? FontWeight.w700 : FontWeight.w500,
                          color: on || f ? Colors.black : Colors.white70)),
                );
              },
            ),
        ]),
      ),
    );
  }
}

// ───────────────────────── settings ─────────────────────────

class PeopleScreen extends StatelessWidget {
  const PeopleScreen({super.key});

  Future<void> _add(BuildContext context, Settings s) async {
    var first = 'Me';
    if (s.profiles.isEmpty) {
      final me = await askText(context, 'First, what\'s your name?', '', hint: 'You keep your apps and teams', maxLength: 16);
      if (me == null || me.trim().isEmpty || !context.mounted) return;
      first = me.trim();
    }
    final n = await askText(context, 'Who else watches?', '', hint: 'Their name', maxLength: 16);
    if (n == null || n.trim().isEmpty) return;
    s.addPerson(n.trim(), firstName: first);
  }

  void _menu(BuildContext context, Settings s, int i) {
    final n = s.profiles.length;
    showMenu2(context, s.profiles[i].name, [
      if (i != s.activeProfile) MenuChoice('Switch to ${s.profiles[i].name}', () => s.switchProfile(i)),
      MenuChoice('Rename', () async {
        final v = await askText(context, 'New name', s.profiles[i].name, maxLength: 16);
        if (v != null && v.trim().isNotEmpty) s.renamePerson(i, v.trim());
      }),
      if (i > 0) MenuChoice('Move left', () => s.movePerson(i, -1)),
      if (i < n - 1) MenuChoice('Move right', () => s.movePerson(i, 1)),
      MenuChoice('Remove ${s.profiles[i].name}', () {
        showMenu2(context, 'Remove ${s.profiles[i].name}?', [
          MenuChoice('Their apps and teams are forgotten. Nothing in the apps themselves changes.', null),
          MenuChoice('Remove', () => s.removePerson(i)),
          MenuChoice('Cancel', () {}),
        ]);
      }),
      MenuChoice('Cancel', () {}),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final s = SettingsScope.of(context);
    return SettingsPage(
      title: 'People',
      subtitle: 'Everyone who watches gets their own apps along the bottom and their own sports teams. '
          'Their names sit at the top left of the home screen, under the greeting: pick one to switch.',
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          for (var i = 0; i < s.profiles.length; i++)
            SettingRow(
              autofocus: i == 0,
              entry: HubEntry(
                Icons.person_rounded,
                s.profiles[i].name,
                '${(i == s.activeProfile ? s.pinned : s.profiles[i].pinned).length} apps · '
                    '${(i == s.activeProfile ? s.sportsTeams : s.profiles[i].teams).length} teams',
                () => _menu(context, s, i),
                value: i == s.activeProfile ? 'Watching now' : '',
              ),
            ),
          SettingRow(
            autofocus: s.profiles.isEmpty,
            entry: HubEntry(Icons.person_add_alt_1_rounded, 'Add a person',
                s.profiles.isEmpty ? 'Right now this TV is set up for one person' : 'Starts with the same apps as you',
                () => _add(context, s)),
          ),
        ]),
      ),
    );
  }
}

/// Keeps the cards fresh while the home screen is showing.
class KeepWatchingTicker {
  Timer? _t;
  void start() {
    _t?.cancel();
    refreshKeepWatching(force: true);
    _t = Timer.periodic(const Duration(minutes: 1), (_) => refreshKeepWatching());
  }

  void stop() => _t?.cancel();
}

// ───────────────────────── now playing ─────────────────────────

class NowSong {
  NowSong(this.package, this.app, this.title, this.artist, this.playing, this.art);
  final String package;
  final String app;
  final String title;
  final String artist;
  final bool playing;
  final Uint8List? art;
}

/// The song playing behind Foyer (Spotify, YouTube Music...), or null.
final ValueNotifier<NowSong?> kNow = ValueNotifier(null);

Future<void> refreshNowPlaying() async {
  try {
    final r = await kChannel.invokeMapMethod<String, dynamic>('nowPlaying');
    if (r == null || r['ok'] != true || r['title'] == null) {
      if (kNow.value != null) kNow.value = null;
      return;
    }
    final art = r['art'];
    final old = kNow.value;
    final n = NowSong('${r['package']}', '${r['app']}', '${r['title']}', '${r['artist']}', r['playing'] == true,
        art is Uint8List ? art : null);
    // only tell the screen when something changed
    if (old == null ||
        old.title != n.title ||
        old.artist != n.artist ||
        old.playing != n.playing ||
        old.package != n.package) {
      kNow.value = n;
    }
  } catch (_) {}
}

Future<void> nowPlayingControl(String action) async {
  final p = kNow.value?.package;
  try {
    await kChannel.invokeMethod<bool>('nowPlayingControl', {'action': action, 'package': p});
  } catch (_) {}
  await Future.delayed(const Duration(milliseconds: 400));
  await refreshNowPlaying();
}

class _NowCard extends StatelessWidget {
  const _NowCard({required this.song});
  final NowSong song;

  Widget _btn(IconData icon, VoidCallback onSelect, {bool big = false}) => FocusButton(
        scale: 1.0,
        onSelect: onSelect,
        builder: (_, f) => AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          width: big ? 64 : 52,
          height: big ? 64 : 52,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: f ? Colors.white : Colors.white.withAlpha(big ? 40 : 20),
          ),
          child: Icon(icon, size: big ? 38 : 30, color: f ? Colors.black : Colors.white),
        ),
      );

  @override
  Widget build(BuildContext context) => FocusTraversalGroup(
        child: Container(
          width: 560,
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(26),
            color: Colors.black.withAlpha(90),
            border: Border.all(color: Colors.white.withAlpha(50), width: 1.5),
          ),
          child: Row(children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(14),
              child: SizedBox(
                width: 84,
                height: 84,
                child: song.art != null
                    ? Image.memory(song.art!, fit: BoxFit.cover, cacheWidth: 168, gaplessPlayback: true)
                    : ColoredBox(
                        color: Colors.white.withAlpha(30),
                        child: const Icon(Icons.music_note_rounded, size: 44, color: Colors.white70)),
              ),
            ),
            const SizedBox(width: 18),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('${song.playing ? 'NOW PLAYING' : 'PAUSED'} · ${song.app.toUpperCase()}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 17, letterSpacing: 1.2, color: Colors.white60)),
                const SizedBox(height: 4),
                Text(song.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w700)),
                Text(song.artist,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 20, color: Colors.white70)),
              ]),
            ),
            const SizedBox(width: 10),
            _btn(Icons.skip_previous_rounded, () => nowPlayingControl('previous')),
            const SizedBox(width: 8),
            _btn(song.playing ? Icons.pause_rounded : Icons.play_arrow_rounded, () => nowPlayingControl('toggle'),
                big: true),
            const SizedBox(width: 8),
            _btn(Icons.skip_next_rounded, () => nowPlayingControl('next')),
          ]),
        ),
      );
}

// ───────────────────────── Keep watching settings ─────────────────────────

class KeepWatchingScreen extends StatelessWidget {
  const KeepWatchingScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final s = SettingsScope.of(context);
    final hidden = s.keepHidden.length + s.keepHiddenApps.length;
    return SettingsPage(
      title: 'Keep watching',
      subtitle: 'The shows you\'re part way through, above your apps, and the song that\'s playing. '
          'Hold OK on a show to hide it, or everything from that app.',
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Wrap(spacing: 16, runSpacing: 16, children: [
            Opt(
                autofocus: true,
                label: 'On',
                selected: s.keepWatching,
                onSelect: () {
                  s.change(() => s.keepWatching = true);
                  refreshKeepWatching(force: true);
                }),
            Opt(label: 'Off', selected: !s.keepWatching, onSelect: () => s.change(() => s.keepWatching = false)),
          ]),
          const Padding(
            padding: EdgeInsets.only(top: 34, bottom: 14),
            child: Text('Now playing', style: TextStyle(fontSize: 28, color: Colors.white70)),
          ),
          Wrap(spacing: 16, runSpacing: 16, children: [
            Opt(label: 'Show the song', selected: s.nowPlaying, onSelect: () => s.change(() => s.nowPlaying = true)),
            Opt(label: 'Don\'t', selected: !s.nowPlaying, onSelect: () => s.change(() => s.nowPlaying = false)),
          ]),
          const Padding(
            padding: EdgeInsets.only(top: 12),
            child: Text('When Spotify or another music app is playing, its song shows first, with play, pause and skip.',
                style: TextStyle(fontSize: 23, color: Colors.white54)),
          ),
          if (hidden > 0) ...[
            const SizedBox(height: 34),
            SettingRow(
              entry: HubEntry(
                Icons.visibility_rounded,
                'Bring back hidden shows',
                [
                  if (s.keepHidden.isNotEmpty) '${s.keepHidden.length} ${s.keepHidden.length == 1 ? 'show' : 'shows'}',
                  if (s.keepHiddenApps.isNotEmpty)
                    '${s.keepHiddenApps.length} ${s.keepHiddenApps.length == 1 ? 'app' : 'apps'}',
                ].join(' and ') + ' hidden',
                () {
                  s.change(() {
                    s.keepHidden = [];
                    s.keepHiddenApps = [];
                  });
                  refreshKeepWatching(force: true);
                },
              ),
            ),
          ],
        ]),
      ),
    );
  }
}
