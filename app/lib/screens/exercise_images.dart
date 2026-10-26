import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';

import '../api/api_client.dart';
import '../models/exercise.dart';
import '../providers.dart';

/// An exercise's images, swipeable, each with its credit underneath; tap the
/// credit for the details and links its license asks for. Then a way to add
/// one.
class ExerciseImages extends StatefulWidget {
  const ExerciseImages({super.key, required this.exercise});

  final Exercise exercise;

  @override
  State<ExerciseImages> createState() => _ExerciseImagesState();
}

class _ExerciseImagesState extends State<ExerciseImages> {
  int _page = 0;

  @override
  Widget build(BuildContext context) {
    final media = widget.exercise.media;
    final text = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    final find = Align(
      alignment: Alignment.centerLeft,
      child: TextButton.icon(
        onPressed: () =>
            context.push('/exercises/${widget.exercise.id}/images'),
        icon: const Icon(Icons.image_search),
        label: Text(media.isEmpty ? 'Find an image' : 'Find another image'),
      ),
    );
    if (media.isEmpty) return find;
    final page = _page.clamp(0, media.length - 1);
    final shown = media[page];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(16),
          child: ColoredBox(
            // Most exercise images are drawn on white.
            color: Colors.white,
            child: AspectRatio(
              aspectRatio: 4 / 3,
              child: PageView(
                onPageChanged: (i) => setState(() => _page = i),
                children: [
                  for (final m in media)
                    Image.network(
                      m.url,
                      fit: BoxFit.contain,
                      semanticLabel: widget.exercise.name,
                      errorBuilder: (_, _, _) => Center(
                        child: Icon(
                          Icons.image_not_supported_outlined,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(height: 6),
        Row(
          children: [
            Expanded(
              child: InkWell(
                onTap: () => showCredit(
                  context,
                  shown.credit,
                  onRemove: shown.mine
                      ? () => _remove(context, widget.exercise, shown)
                      : null,
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Row(
                    children: [
                      Icon(
                        Icons.info_outline,
                        size: 16,
                        color: scheme.onSurfaceVariant,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          shown.credit.credit,
                          style: text.bodySmall?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            if (media.length > 1)
              Text(
                '${page + 1} of ${media.length}',
                style: text.labelMedium?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
          ],
        ),
        find,
      ],
    );
  }

  Future<void> _remove(BuildContext context, Exercise ex, Media m) async {
    final container = ProviderScope.containerOf(context);
    final messenger = ScaffoldMessenger.of(context);
    try {
      await container
          .read(apiClientProvider)
          .delete('/exercises/${ex.id}/media/${m.id}');
      container.invalidate(exerciseProvider(ex.id));
    } on ApiException catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
    }
  }
}

/// The full credit for an image, with links to its author, license and the
/// page it came from. [onRemove] offers removing it.
Future<void> showCredit(
  BuildContext context,
  Credit credit, {
  VoidCallback? onRemove,
}) => showModalBottomSheet<void>(
  context: context,
  showDragHandle: true,
  builder: (context) {
    Widget link(IconData icon, String title, String? label, String? url) =>
        ListTile(
          leading: Icon(icon),
          title: Text(title),
          subtitle: label == null ? null : Text(label),
          trailing: url == null ? null : const Icon(Icons.open_in_new),
          onTap: url == null
              ? null
              : () => launchUrl(
                  Uri.parse(url),
                  mode: LaunchMode.externalApplication,
                ),
        );
    return SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
            child: Text(
              'Image credit',
              style: Theme.of(context).textTheme.titleLarge,
            ),
          ),
          if (credit.author != null)
            link(Icons.person_outline, 'By', credit.author, credit.authorUrl),
          if (credit.license != null)
            link(
              Icons.copyright_outlined,
              'License',
              credit.license,
              credit.licenseUrl,
            ),
          if (credit.sourceUrl != null)
            link(Icons.public, 'From wger', null, credit.sourceUrl),
          if (credit.derivativeSourceUrl != null)
            link(
              Icons.call_split,
              'Adapted from',
              credit.derivativeSourceUrl,
              credit.derivativeSourceUrl,
            ),
          if (onRemove != null) ...[
            const Divider(),
            ListTile(
              leading: const Icon(Icons.delete_outline),
              title: const Text('Remove this image'),
              onTap: () {
                Navigator.pop(context);
                onRemove();
              },
            ),
          ],
          const SizedBox(height: 8),
        ],
      ),
    );
  },
);

final _imageSearchProvider = FutureProvider.autoDispose
    .family<List<ImageCandidate>, (String, String)>((ref, args) async {
      final (exerciseId, query) = args;
      final json = await ref
          .watch(apiClientProvider)
          .get(
            '/exercises/$exerciseId/image-search',
            query: {if (query.isNotEmpty) 'q': query},
          );
      return [for (final c in json as List) ImageCandidate.fromJson(c)];
    });

/// Search wger for an image of this exercise and add one. Only images whose
/// license allows it and whose author is named are offered.
class ImageSearchScreen extends ConsumerStatefulWidget {
  const ImageSearchScreen({super.key, required this.exerciseId});

  final String exerciseId;

  @override
  ConsumerState<ImageSearchScreen> createState() => _ImageSearchScreenState();
}

class _ImageSearchScreenState extends ConsumerState<ImageSearchScreen> {
  final _controller = TextEditingController();
  String? _query; // null until the exercise's name is known
  bool _adding = false;

  Future<void> _pick(ImageCandidate c) async {
    final use = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(c.exerciseName),
        content: SizedBox(
          width: 420,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: ColoredBox(
                  color: Colors.white,
                  child: AspectRatio(
                    aspectRatio: 4 / 3,
                    child: _thumbnail(c.thumbnailUrl),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Text(c.credit.credit),
              const SizedBox(height: 4),
              Text(
                'A copy is kept in Dead Bug with this credit. wger leaves out '
                'images marked AI-generated, but not every one is marked, so '
                'skip any that look generated.',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => showCredit(context, c.credit),
            child: const Text('Credit details'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Use this image'),
          ),
        ],
      ),
    );
    if (use != true || !mounted) return;
    setState(() => _adding = true);
    try {
      await ref.read(apiClientProvider).post(
        '/exercises/${widget.exerciseId}/media',
        {'source': c.source, 'ref': c.ref},
      );
      ref.invalidate(exerciseProvider(widget.exerciseId));
      if (mounted) context.pop();
    } on ApiException catch (e) {
      if (mounted) {
        setState(() => _adding = false);
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(e.message)));
      }
    }
  }

  /// wger's server doesn't allow the web app to read its images, so on the web
  /// they're shown as plain page images instead.
  static Widget _thumbnail(String url) => Image.network(
    url,
    fit: BoxFit.contain,
    webHtmlElementStrategy: WebHtmlElementStrategy.prefer,
    errorBuilder: (_, _, _) =>
        const Center(child: Icon(Icons.image_not_supported_outlined)),
  );

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    if (_query == null) {
      final name = ref.watch(exerciseProvider(widget.exerciseId)).value?.name;
      if (name != null) {
        _query = name;
        _controller.text = name;
      }
    }
    final query = _query;
    final results = query == null
        ? null
        : ref.watch(_imageSearchProvider((widget.exerciseId, query)));
    return Scaffold(
      appBar: AppBar(title: const Text('Find an image')),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
            child: TextField(
              controller: _controller,
              textInputAction: TextInputAction.search,
              decoration: const InputDecoration(
                prefixIcon: Icon(Icons.search),
                hintText: 'Search wger',
              ),
              onSubmitted: (q) => setState(() => _query = q.trim()),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
            child: Text(
              'Images from wger.de, shown only when their license allows it '
              'and their author is named. AI-generated images are left out.',
              style: text.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
            ),
          ),
          if (_adding) const LinearProgressIndicator(),
          Expanded(
            child: switch (results) {
              null => const Center(child: CircularProgressIndicator()),
              AsyncError(:final error) => Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text('$error', textAlign: TextAlign.center),
                      const SizedBox(height: 12),
                      FilledButton.tonal(
                        onPressed: () => ref.invalidate(
                          _imageSearchProvider((widget.exerciseId, query!)),
                        ),
                        child: const Text('Retry'),
                      ),
                    ],
                  ),
                ),
              ),
              AsyncData(:final value) when value.isEmpty => Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Text(
                    'No images found for "$query". Try a shorter or '
                    'different name.',
                    textAlign: TextAlign.center,
                  ),
                ),
              ),
              AsyncData(:final value) => GridView.builder(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                  maxCrossAxisExtent: 220,
                  mainAxisSpacing: 12,
                  crossAxisSpacing: 12,
                  childAspectRatio: 0.78,
                ),
                itemCount: value.length,
                itemBuilder: (context, i) {
                  final c = value[i];
                  return Card(
                    margin: EdgeInsets.zero,
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      onTap: _adding ? null : () => _pick(c),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Expanded(
                            child: ColoredBox(
                              color: Colors.white,
                              child: _thumbnail(c.thumbnailUrl),
                            ),
                          ),
                          Padding(
                            padding: const EdgeInsets.fromLTRB(10, 8, 10, 10),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  c.exerciseName,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: text.titleSmall,
                                ),
                                Text(
                                  c.credit.credit,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: text.bodySmall?.copyWith(
                                    color: scheme.onSurfaceVariant,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
              _ => const Center(child: CircularProgressIndicator()),
            },
          ),
        ],
      ),
    );
  }
}
