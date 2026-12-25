import 'package:flutter/material.dart';

import '../data/auto_sync.dart';
import '../data/board.dart';
import '../data/pairing.dart';
import '../data/store.dart';
import 'art.dart';
import 'editor.dart';
import 'pair.dart';

enum LibraryAction {
  camera,
  gallery,
  quote,
  edit,
  complete,
  delete,
  publish,
  send,
  yourTv,
  choose,
  update,
  tvStatus,
  showOnTv,
  takeOffTv,
  settings,
  play,
  load,
  folder,
  signOut,
  clear,
}

class Library extends StatelessWidget {
  const Library({
    super.key,
    required this.board,
    required this.store,
    required this.action,
    required this.reorder,
    required this.busy,
    required this.driveEnabled,
    required this.status,
    this.tv,
    this.tvStatus = const TvStatus(TvMood.unpaired),
  });
  final Board board;
  final BoardStore store;
  final void Function(LibraryAction action, int? index) action;
  final void Function(int, int) reorder;
  final bool busy, driveEnabled;
  final String status;
  final PairedTv? tv;
  final TvStatus tvStatus;

  @override
  Widget build(BuildContext context) {
    final paired = tv != null;
    final cards = board.cards;
    // Samples are only here to look at until the user changes one.
    final sample = identical(board, Board.demo);
    final active = board.active(DateTime.now());
    final hero = active.firstOrNull ?? cards.firstOrNull;
    final count = cards.length;
    return Scaffold(
      appBar: AppBar(
        title: const FittedBox(fit: BoxFit.scaleDown, child: Brand()),
        actions: [
          IconButton(
            tooltip: paired ? 'Update TV now' : 'Sync TV',
            icon: const Icon(Icons.sync_rounded),
            onPressed: busy
                ? null
                : () => action(
                    paired ? LibraryAction.update : LibraryAction.send,
                    null,
                  ),
          ),
          if (driveEnabled)
            IconButton(
              tooltip: 'Google Drive',
              icon: const Icon(Icons.cloud_outlined),
              onPressed: busy
                  ? null
                  : () => action(LibraryAction.publish, null),
            ),
          IconButton(
            tooltip: 'Playback settings',
            icon: const Icon(Icons.tune_rounded),
            onPressed: busy ? null : () => action(LibraryAction.settings, null),
          ),
          const SizedBox(width: 6),
        ],
      ),
      body: SafeArea(
        child: IgnorePointer(
          ignoring: busy,
          child: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 700),
              child: CustomScrollView(
                slivers: [
                  SliverPadding(
                    padding: const EdgeInsets.fromLTRB(20, 6, 20, 10),
                    sliver: SliverToBoxAdapter(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'My board',
                            style: display.copyWith(fontSize: 40),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            '$count ${count == 1 ? 'card' : 'cards'}   ·   ${durationLabel(board.seconds)} default   ·   $status',
                            style: const TextStyle(
                              color: sub,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                          if (paired)
                            TvLine(
                              tvStatus,
                              () => action(LibraryAction.tvStatus, null),
                            ),
                          const SizedBox(height: 18),
                          if (hero != null)
                            ClipRRect(
                              borderRadius: BorderRadius.circular(20),
                              child: AspectRatio(
                                aspectRatio: 16 / 9,
                                child: Stack(
                                  fit: StackFit.expand,
                                  children: [
                                    Artwork(hero, store),
                                    if (active.isEmpty)
                                      const ColoredBox(
                                        color: Colors.black54,
                                        child: Center(
                                          child: Text(
                                            'No cards scheduled right now',
                                            style: TextStyle(color: paper),
                                          ),
                                        ),
                                      ),
                                    Material(
                                      color: Colors.transparent,
                                      child: InkWell(
                                        onTap: () =>
                                            action(LibraryAction.play, null),
                                        child: Align(
                                          alignment: Alignment.topRight,
                                          child: Padding(
                                            padding: const EdgeInsets.all(12),
                                            child: DecoratedBox(
                                              decoration: BoxDecoration(
                                                color: Colors.black54,
                                                borderRadius:
                                                    BorderRadius.circular(24),
                                              ),
                                              child: const Padding(
                                                padding: EdgeInsets.fromLTRB(
                                                  10,
                                                  6,
                                                  14,
                                                  6,
                                                ),
                                                child: Row(
                                                  mainAxisSize:
                                                      MainAxisSize.min,
                                                  children: [
                                                    Icon(
                                                      Icons.play_arrow_rounded,
                                                      color: paper,
                                                    ),
                                                    SizedBox(width: 3),
                                                    Text(
                                                      'Play',
                                                      style: TextStyle(
                                                        color: paper,
                                                        fontWeight:
                                                            FontWeight.w700,
                                                      ),
                                                    ),
                                                  ],
                                                ),
                                              ),
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            )
                          else
                            Container(
                              alignment: Alignment.center,
                              padding: const EdgeInsets.symmetric(
                                vertical: 46,
                                horizontal: 24,
                              ),
                              decoration: BoxDecoration(
                                color: ink,
                                borderRadius: BorderRadius.circular(20),
                              ),
                              child: Column(
                                children: [
                                  const Icon(
                                    Icons.wb_twilight_rounded,
                                    size: 48,
                                    color: citrus,
                                  ),
                                  Text(
                                    'Start with one goal.',
                                    style: display.copyWith(
                                      fontSize: 27,
                                      color: paper,
                                    ),
                                  ),
                                  const SizedBox(height: 10),
                                  const Text(
                                    'Add a photo or write a few words.',
                                    style: TextStyle(color: paper),
                                  ),
                                ],
                              ),
                            ),
                          const SizedBox(height: 14),
                          Row(
                            children: [
                              Expanded(
                                child: FilledButton.icon(
                                  onPressed: () =>
                                      action(LibraryAction.gallery, null),
                                  icon: const Icon(
                                    Icons.add_photo_alternate_outlined,
                                  ),
                                  label: const Text('Photos'),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: FilledButton.tonalIcon(
                                  onPressed: () =>
                                      action(LibraryAction.quote, null),
                                  icon: const Icon(Icons.short_text_rounded),
                                  label: const Text('Text'),
                                ),
                              ),
                              const SizedBox(width: 8),
                              IconButton.outlined(
                                onPressed: () =>
                                    action(LibraryAction.camera, null),
                                tooltip: 'Take a photo',
                                icon: const Icon(Icons.photo_camera_outlined),
                                style: IconButton.styleFrom(
                                  minimumSize: const Size(50, 50),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 18),
                          if (count > 0)
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    'Cards',
                                    style: display.copyWith(fontSize: 26),
                                  ),
                                ),
                                PopupMenuButton<LibraryAction>(
                                  tooltip: 'Board actions',
                                  icon: const Icon(Icons.more_horiz),
                                  onSelected: (choice) => action(choice, null),
                                  itemBuilder: (_) => const [
                                    PopupMenuItem(
                                      value: LibraryAction.clear,
                                      child: Text('Clear board'),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                        ],
                      ),
                    ),
                  ),
                  SliverPadding(
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    sliver: SliverReorderableList(
                      itemCount: count,
                      onReorder: reorder,
                      itemBuilder: (context, i) {
                        final slide = cards[i];
                        final shown =
                            !sample && tv?.shown.contains(slide.id) == true;
                        return Material(
                          key: ValueKey(slide.id),
                          color: paper,
                          child: InkWell(
                            onTap: () => action(LibraryAction.edit, i),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(vertical: 8),
                              child: Row(
                                children: [
                                  ClipRRect(
                                    borderRadius: BorderRadius.circular(9),
                                    child: SizedBox(
                                      width: 86,
                                      height: 54,
                                      child: Artwork(
                                        slide,
                                        store,
                                        thumbnail: true,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          slide.label,
                                          overflow: TextOverflow.ellipsis,
                                          maxLines: 2,
                                          style: const TextStyle(
                                            fontSize: 15,
                                            height: 1.22,
                                            fontWeight: FontWeight.w700,
                                          ),
                                        ),
                                        const SizedBox(height: 3),
                                        Row(
                                          children: [
                                            if (shown) ...[
                                              const Icon(
                                                Icons.tv,
                                                size: 15,
                                                color: sub,
                                                semanticLabel: 'On your TV',
                                              ),
                                              const SizedBox(width: 5),
                                            ],
                                            Expanded(
                                              child: Text(
                                                slide.completed != true &&
                                                        !slide.visible(
                                                          DateTime.now(),
                                                        )
                                                    ? 'Off schedule'
                                                    : slide.description,
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: const TextStyle(
                                                  color: sub,
                                                  fontSize: 13,
                                                ),
                                              ),
                                            ),
                                          ],
                                        ),
                                      ],
                                    ),
                                  ),
                                  PopupMenuButton<LibraryAction>(
                                    tooltip: 'Card actions',
                                    icon: const Icon(Icons.more_vert, size: 21),
                                    onSelected: (choice) => action(choice, i),
                                    itemBuilder: (_) => [
                                      if (tv?.ready == true && !sample)
                                        PopupMenuItem(
                                          value: shown
                                              ? LibraryAction.takeOffTv
                                              : LibraryAction.showOnTv,
                                          child: Text(
                                            shown
                                                ? 'Take off TV'
                                                : 'Show on TV',
                                          ),
                                        ),
                                      if (slide.completed != null)
                                        PopupMenuItem(
                                          value: LibraryAction.complete,
                                          child: Text(
                                            slide.completed!
                                                ? 'Reopen action'
                                                : 'Mark as done',
                                          ),
                                        ),
                                      const PopupMenuItem(
                                        value: LibraryAction.edit,
                                        child: Text('Edit card'),
                                      ),
                                      const PopupMenuItem(
                                        value: LibraryAction.delete,
                                        child: Text('Remove card'),
                                      ),
                                    ],
                                  ),
                                  ReorderableDragStartListener(
                                    index: i,
                                    child: const SizedBox(
                                      width: 32,
                                      height: 48,
                                      child: Icon(
                                        Icons.drag_handle_rounded,
                                        color: sub,
                                        size: 21,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                  const SliverToBoxAdapter(child: SizedBox(height: 16)),
                ],
              ),
            ),
          ),
        ),
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 10),
          child: Center(
            heightFactor: 1,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 660),
              child: SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  style: FilledButton.styleFrom(
                    backgroundColor: citrus,
                    foregroundColor: ink,
                  ),
                  onPressed: busy
                      ? null
                      : () => action(
                          paired ? LibraryAction.yourTv : LibraryAction.send,
                          null,
                        ),
                  icon: const Icon(Icons.cast_rounded),
                  label: Text(
                    busy
                        ? 'Working…'
                        : paired
                        ? 'Your TV'
                        : 'Send to TV',
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
