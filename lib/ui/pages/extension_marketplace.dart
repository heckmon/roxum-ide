import 'dart:convert';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:markdown_widget/markdown_widget.dart';
import 'package:material_ui/material_ui.dart';
import 'package:roxum/bloc/ui_bloc/ui_bloc.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../utils/extension_manager.dart';
import '../../utils/themes.dart';
import 'extension_debugger.dart';

const double _expandedHeight = 160;
const double _searchRowHeight = 64;
const List<String> _categories = ['ALL', 'THEMES', 'ICON THEMES', 'LSP', 'TERMINAL', 'UTILS'];

String _categoryLabel(ExtensionCategory c) => switch (c) {
  ExtensionCategory.theme => 'THEMES',
  ExtensionCategory.iconTheme => 'ICON THEMES',
  ExtensionCategory.lsp => 'LSP',
  ExtensionCategory.terminal => 'TERMINAL',
  ExtensionCategory.utils => 'UTILS',
};

class ExtensionMarketplace extends StatefulWidget {
  const ExtensionMarketplace({super.key});

  @override
  State<ExtensionMarketplace> createState() => _ExtensionMarketplaceState();
}

class _ExtensionMarketplaceState extends State<ExtensionMarketplace> {
  final _searchController = TextEditingController();
  Future<String?>? _registryFuture;
  String _selectedCategory = 'ALL';

  @override
  void initState() {
    super.initState();
    _registryFuture = ExtensionManager.fetchRegistry();
    _searchController.addListener(_onQueryChanged);
  }

  void _onQueryChanged() => setState(() {});

  @override
  void dispose() {
    _searchController.removeListener(_onQueryChanged);
    _searchController.dispose();
    super.dispose();
  }

  void _openDebugger(BuildContext context) {
    Navigator.of(context).push(
      PageRouteBuilder(
        pageBuilder: (context, animation, secondaryAnimation) {
          final extManager = context.read<ExtensionCubit>().state.extManager;
          return ExtensionDebugger(bridge: extManager.devBridge);
        },
        transitionsBuilder: (context, animation, secondaryAnimation, child) {
          return SizeTransition(sizeFactor: animation, child: child);
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: BlocBuilder<AppThemeCubit, AppThemeState>(
        builder: (_, themeState) {
          final appTheme = themeState.appTheme;
          return SafeArea(
            bottom: false,
            child: DefaultTextStyle(
              style: TextStyle(color: appTheme.selectScreenCardTextColor),
              child: RefreshIndicator(
                backgroundColor: appTheme.editorPageDrawerBg,
                color: Colors.blue,
                onRefresh: () async {
                  setState(() {
                    _registryFuture = ExtensionManager.fetchRegistry();
                  });
                },
                child: CustomScrollView(
                  slivers: [
                    SliverAppBar(
                      pinned: true,
                      automaticallyImplyLeading: false,
                      elevation: 0,
                      backgroundColor: Theme.of(context).scaffoldBackgroundColor,
                      expandedHeight: _expandedHeight,
                      collapsedHeight: _searchRowHeight,
                      flexibleSpace: _MarketplaceHeader(
                        controller: _searchController,
                        selectedCategory: _selectedCategory,
                        onCategorySelected: (c) => setState(() => _selectedCategory = c),
                        onOpenDebugger: () => _openDebugger(context),
                      ),
                    ),
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const .only(right: 20),
                        child: Row(
                          spacing: 3,
                          mainAxisAlignment: .end,
                          children: [
                            Text(
                              "Want to publish an extensions here?",
                              style: TextStyle(
                                color: appTheme.selectScreenCardTextColor.withAlpha(220),
                                fontSize: 9
                              )
                            ),
                            InkWell(
                              onTap: () => launchUrl(Uri.parse('https://heckmon.github.io/roxum-ide/docs/Extension/intro')),
                              child: Text(
                                "See docs",
                                style: TextStyle(
                                  color: Colors.blue,
                                  decoration: .underline,
                                  fontSize: 9
                                )
                              ),
                            )
                          ]
                        ),
                      ),
                    ),
                    SliverToBoxAdapter(
                      child: FutureBuilder<String?>(
                        future: _registryFuture,
                        builder: (_, registrySnapshot) {
                          final appTheme = context.read<AppThemeCubit>().state.appTheme;

                          if (registrySnapshot.connectionState ==
                              ConnectionState.waiting) {
                            return Padding(
                              padding: const EdgeInsets.all(24),
                              child: Center(
                                child: CircularProgressIndicator(
                                  color: Colors.blue.shade400,
                                ),
                              ),
                            );
                          }

                          if (!registrySnapshot.hasData ||
                              registrySnapshot.hasError) {
                            return _StatusMessage(
                              icon: Icons.signal_wifi_connected_no_internet_4_rounded,
                              message: 'Failed to fetch extension registery',
                              color: appTheme.selectScreenCardTextColor,
                            );
                          }

                          final parsed = jsonDecode(registrySnapshot.data!);
                          final extensions = (parsed['extensions'] as List<dynamic>?)?.cast<Map<String, dynamic>>() ?? [];
                          final int? count = parsed['count'];

                          if (count == null || extensions.isEmpty) {
                            return _StatusMessage(
                              icon: Icons.running_with_errors_rounded,
                              message: 'Failed to load extensions',
                              color: appTheme.selectScreenCardTextColor,
                            );
                          }

                          final decoded = Extension.fromJsonList(extensions);
                          final query = _searchController.text.trim().toLowerCase();

                          final filtered = decoded.where((ext) {
                            if (_selectedCategory != 'ALL' && _categoryLabel(ext.category) != _selectedCategory) {
                              return false;
                            }
                            if (query.isEmpty) return true;
                            return ext.name.toLowerCase().contains(query) ||
                                ext.description.toLowerCase().contains(query) ||
                                ext.author.toLowerCase().contains(query);
                          }).toList();

                          return Column(
                            children: [
                              Container(
                                height: 50,
                                padding: const EdgeInsets.symmetric(horizontal: 20),
                                margin: const EdgeInsets.symmetric(vertical: 10),
                                color: appTheme.editorPageToolSelectedBgColor.withAlpha(150),
                                alignment: Alignment.centerLeft,
                                child: Text(
                                  'SHOWING ${filtered.length} EXTENSIONS',
                                  style: const TextStyle(fontSize: 12),
                                ),
                              ),
                              if (filtered.isEmpty)
                                _StatusMessage(
                                  icon: Icons.search_off_rounded,
                                  message: 'No extensions match your filter',
                                  color: appTheme.selectScreenCardTextColor,
                                )
                              else
                                for (final ext in filtered)
                                  _ExtensionCard(key: ValueKey(ext.id), ext: ext, appTheme: appTheme),
                            ],
                          );
                        },
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

class _MarketplaceHeader extends StatelessWidget {
  const _MarketplaceHeader({
    required this.controller,
    required this.onOpenDebugger,
    required this.selectedCategory,
    required this.onCategorySelected,
  });

  final TextEditingController controller;
  final VoidCallback onOpenDebugger;
  final String selectedCategory;
  final ValueChanged<String> onCategorySelected;

  @override
  Widget build(BuildContext context) {
    final appTheme = context.watch<AppThemeCubit>().state.appTheme;

    final settings =
        context.dependOnInheritedWidgetOfExactType<FlexibleSpaceBarSettings>()!;
    final range = settings.maxExtent - settings.minExtent;
    final expansion = range <= 0
        ? 0.0
        : ((settings.currentExtent - settings.minExtent) / range).clamp(0.0, 1.0);

    return Stack(
      children: [
        Positioned(
          left: 0,
          right: 0,
          top: 0,
          bottom: _searchRowHeight,
          child: ClipRect(
            child: Align(
              alignment: Alignment.topCenter,
              heightFactor: expansion,
              child: Opacity(
                opacity: expansion,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(10, 8, 10, 0),
                      child: Align(
                        alignment: Alignment.centerRight,
                        child: _DevExtensionButton(
                          appTheme: appTheme,
                          onTap: onOpenDebugger,
                        ),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(
                          vertical: 8, horizontal: 10),
                      child: SizedBox(
                        height: 36,
                        child: SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: Row(
                            children: [
                              for (final item in _categories)
                                Padding(
                                  padding: const EdgeInsets.only(right: 6),
                                  child: GestureDetector(
                                    behavior: HitTestBehavior.opaque,
                                    onTap: () => onCategorySelected(item),
                                    child: Card(
                                      margin: EdgeInsets.zero,
                                      color: item == selectedCategory
                                          ? appTheme.editorPageToolSelectedBgColor
                                          : appTheme.editorPageToolSelectedBgColor
                                              .withAlpha(100),
                                      shape: RoundedRectangleBorder(
                                        borderRadius: BorderRadius.circular(6),
                                        side: BorderSide(
                                          color: item == selectedCategory
                                              ? Colors.blue
                                              : appTheme
                                                  .editorPageToolSelectedBgColor,
                                          width: item == selectedCategory ? 1.5 : 1,
                                        ),
                                      ),
                                      child: Padding(
                                        padding: const EdgeInsets.all(9.5),
                                        child: Text(
                                          item,
                                          style: TextStyle(
                                            color: appTheme
                                                .selectScreenCardTextColor
                                                .withAlpha(220),
                                            fontSize: 10,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          height: _searchRowHeight + 8,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
            child: TextField(
              controller: controller,
              style: TextStyle(color: appTheme.selectScreenCardTextColor),
              cursorColor: appTheme.selectScreenCardTextColor.withAlpha(200),
              decoration: InputDecoration(
                filled: true,
                fillColor:
                    appTheme.editorPageToolSelectedBgColor.withAlpha(200),
                hintText: 'Search extensions in marketplace',
                hintStyle: TextStyle(
                  color: appTheme.selectScreenCardTextColor.withAlpha(130),
                ),
                prefixIcon: const Icon(Icons.search),
                prefixIconColor: appTheme.selectScreenCardTextColor,
                contentPadding: const EdgeInsets.symmetric(vertical: 8),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(20),
                  borderSide: const BorderSide(color: Colors.transparent),
                ),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(20),
                  borderSide: const BorderSide(color: Colors.transparent),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _DevExtensionButton extends StatelessWidget {
  final AppTheme appTheme;
  final VoidCallback onTap;

  const _DevExtensionButton({required this.appTheme, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(5),
      child: Container(
        padding: const EdgeInsets.all(4),
        decoration: BoxDecoration(
          color: appTheme.editorPageToolSelectedBgColor.withAlpha(150),
          border: Border.all(
            color: appTheme.selectScreenCardTextColor.withAlpha(110),
          ),
          borderRadius: BorderRadius.circular(5),
        ),
        child: Text(
          'Install Dev Extension',
          style: TextStyle(
            fontSize: 10,
            color: appTheme.selectScreenCardTextColor.withAlpha(220),
          ),
        ),
      ),
    );
  }
}

class _StatusMessage extends StatelessWidget {
  const _StatusMessage(
      {required this.icon, required this.message, required this.color});

  final IconData icon;
  final String message;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(24),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, color: color),
            const SizedBox(height: 8),
            Text(message, style: TextStyle(color: color)),
          ],
        ),
      ),
    );
  }
}

Widget? _buildIcon(String? icon) {
  if (icon == null) return null;
  if (icon.endsWith('.svg')) {
    return SvgPicture.network(icon, width: 28, height: 28);
  }
  if (icon.endsWith('.png')) {
    return Image.network(icon, width: 28, height: 28);
  }
  return null;
}

class _ExtensionCard extends StatefulWidget {
  const _ExtensionCard({super.key, required this.ext, required this.appTheme});

  final Extension ext;
  final AppTheme appTheme;

  @override
  State<_ExtensionCard> createState() => _ExtensionCardState();
}

class _ExtensionCardState extends State<_ExtensionCard> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final ext = widget.ext;
    final appTheme = widget.appTheme;
    final manager = context.read<ExtensionCubit>().state.extManager;

    return AnimatedBuilder(
      animation: Listenable.merge([manager.installedIds, manager.busyIds]),
      builder: (context, _) {
        final installed = manager.installedIds.value.contains(ext.id);
        final busy = manager.busyIds.value.contains(ext.id);
        final outdated = manager.hasUpdate(ext);

        return Padding(
          padding: const EdgeInsets.all(3),
          child: Card(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                ListTile(
                  onTap: () => _showDetails(context, manager),
                  leading: _buildIcon(ext.icon),
                  title: Text(ext.name, maxLines: 1, overflow: .ellipsis),
                  subtitle: Padding(
                    padding: const EdgeInsets.only(top: 3),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 3.5),
                          child: Text(
                            ext.description,
                            maxLines: 2,
                            overflow: .ellipsis,
                            style: TextStyle(
                              fontSize: 13,
                              color: appTheme.selectScreenCardTextColor.withAlpha(180),
                            ),
                          ),
                        ),
                        InkWell(
                          onTap: () => launchUrl(Uri.parse(
                              'https://github.com/${ext.author}')),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              CircleAvatar(
                                radius: 9,
                                backgroundImage: NetworkImage(
                                    'https://github.com/${ext.author}.png'),
                              ),
                              const SizedBox(width: 6),
                              Text(ext.author,
                                style: TextStyle(
                                  color: Colors.blue.shade600,
                                  fontSize: 12)
                                ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  trailing: busy
                    ? IconButton(
                        tooltip: _expanded ? 'Hide logs' : 'Show logs',
                        icon: AnimatedRotation(
                          turns: _expanded ? 0.5 : 0,
                          duration: const Duration(milliseconds: 200),
                          child: Icon(
                            Icons.expand_more,
                            color: appTheme.selectScreenCardTextColor,
                          ),
                        ),
                        onPressed: () => setState(() => _expanded = !_expanded),
                      )
                    : installed
                        ? Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (outdated)
                                IconButton(
                                  tooltip: 'Update to ${ExtensionManager.shortCommit(ext.latestCommit)}',
                                  icon: const Icon(Icons.system_update_alt, color: Colors.amber),
                                  onPressed: () => _update(context, manager),
                                ),
                              IconButton(
                                tooltip: 'Uninstall',
                                icon: const Icon(Icons.delete_outline, color: Colors.red),
                                onPressed: () => _uninstall(context, manager),
                              ),
                            ],
                          )
                        : null,
                ),
                AnimatedSize(
                  duration: const Duration(milliseconds: 200),
                  curve: Curves.easeInOut,
                  alignment: Alignment.topCenter,
                  child: busy && _expanded
                    ? _InstallLogPanel(
                        extId: ext.id,
                        manager: manager,
                        appTheme: appTheme,
                      )
                    : const SizedBox.shrink(),
                ),
                if (busy)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(2),
                      child: const LinearProgressIndicator(minHeight: 3),
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  Future<void> _update(BuildContext context, ExtensionManager manager) async {
    try {
      await manager.installExtension(widget.ext);
      ExtensionManager.showInfoMessage('Updated ${widget.ext.name}');
    } catch (e) {
      ExtensionManager.showErrorMessage('Update failed: $e');
    }
  }

  Future<void> _uninstall(BuildContext context, ExtensionManager manager) async {
    if (!await _confirmUninstall(context, widget.ext, widget.appTheme)) return;
    try {
      await manager.uninstallExtension(widget.ext.id);
      ExtensionManager.showInfoMessage('Uninstalled ${widget.ext.name}');
    } catch (e) {
      ExtensionManager.showErrorMessage('Failed: $e');
    }
  }

  void _showDetails(BuildContext context, ExtensionManager manager) {
    showDialog(
      context: context,
      builder: (_) => _ExtensionDetailsDialog(
        ext: widget.ext,
        manager: manager,
        appTheme: widget.appTheme,
      ),
    );
  }
}

class _ExtensionDetailsDialog extends StatefulWidget {
  const _ExtensionDetailsDialog({
    required this.ext,
    required this.manager,
    required this.appTheme,
  });

  final Extension ext;
  final ExtensionManager manager;
  final AppTheme appTheme;

  @override
  State<_ExtensionDetailsDialog> createState() => _ExtensionDetailsDialogState();
}

class _ExtensionDetailsDialogState extends State<_ExtensionDetailsDialog> {
  String? _readme;
  Map<String, dynamic>? _manifest;
  String? _manifestError;
  bool _loading = true;
  bool _expanded = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final results = await Future.wait<Object?>([
      ExtensionManager.fetchManifest(widget.ext),
      ExtensionManager.fetchReadme(widget.ext),
    ]);
    if (!mounted) return;

    final manifest = results[0] as Map<String, dynamic>?;
    final readme = results[1] as String?;
    final error = ExtensionManager.validateManifest(manifest);

    setState(() {
      _manifest = manifest;
      _readme = readme;
      _manifestError = error;
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final ext = widget.ext;
    final manager = widget.manager;
    final appTheme = widget.appTheme;
    final version = _manifest?['version']?.toString();

    return DefaultTextStyle(
      style: TextStyle(color: appTheme.selectScreenCardTextColor),
      child: Dialog(
        clipBehavior: .antiAlias,
        shape: RoundedRectangleBorder(borderRadius: .circular(20)),
        backgroundColor: appTheme.selectScreenCardsBg,
        insetPadding: const .all(20),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.of(context).size.height * 0.85,
            maxWidth: 520,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Flexible(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(child: _buildHeader(ext, appTheme)),
                          IconButton(
                            onPressed: () => launchUrl(Uri.parse(ext.repoUrl)),
                            icon: Icon(Icons.open_in_new),
                            style: IconButton.styleFrom(
                              foregroundColor: appTheme.selectScreenCardTextColor,
                              backgroundColor: appTheme.selectScreenCardTextColor.withAlpha(50),
                              shape: RoundedRectangleBorder(
                                borderRadius: .circular(8)
                              )
                            ),
                          )
                        ],
                      ),
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          _pill(_categoryLabel(ext.category), appTheme),
                          if (version != null) _pill('v$version', appTheme),
                        ],
                      ),
                      if (_manifestError != null) ...[
                        const SizedBox(height: 12),
                        _invalidBanner(_manifestError!),
                      ],
                      const SizedBox(height: 12),
                      Text(
                        ext.description,
                        style: TextStyle(
                          fontSize: 14,
                          height: 1.45,
                          color: appTheme.selectScreenCardTextColor,
                          fontWeight: .w600
                        )
                      ),
                      const SizedBox(height: 16),
                      Divider(color: appTheme.selectScreenCardTextColor.withAlpha(40)),
                      const SizedBox(height: 8),
                      _buildReadme(appTheme),
                    ],
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                decoration: BoxDecoration(
                  color: appTheme.selectScreenCardsBg,
                  border: Border(
                    top: BorderSide(
                      color: appTheme.selectScreenCardTextColor.withAlpha(30),
                    ),
                  ),
                ),
                child: _ExtensionAction(
                  ext: ext,
                  manager: manager,
                  fullWidth: true,
                  enabled: !_loading && _manifestError == null,
                  appTheme: appTheme,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _invalidBanner(String reason) {
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: Colors.red.shade900.withAlpha(70),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: Colors.red.shade400.withAlpha(120)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(Icons.error_outline, color: Colors.redAccent, size: 18),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Invalid extension',
                  style: TextStyle(
                    color: Colors.redAccent,
                    fontWeight: FontWeight.w600,
                    fontSize: 13,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  reason,
                  style: TextStyle(
                    color: Colors.redAccent.withAlpha(220),
                    fontSize: 11,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildHeader(Extension ext, AppTheme appTheme) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildIcon(ext.icon) ??
          Container(
            width: 28,
            height: 28,
            decoration: BoxDecoration(
              color: appTheme.editorPageToolSelectedBgColor,
              borderRadius: BorderRadius.circular(6),
            ),
            child: const Icon(Icons.extension, size: 18),
          ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                ext.name,
                style: TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w600,
                  color: appTheme.selectScreenCardTextColor
                )
              ),
              const SizedBox(height: 4),
              InkWell(
                onTap: () => launchUrl(Uri.parse('https://github.com/${ext.author}')),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    CircleAvatar(
                      radius: 6.5,
                      backgroundImage: NetworkImage('https://github.com/${ext.author}.png'),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      ext.author,
                      style: TextStyle(
                        color: Colors.blue.shade400, fontSize: 12.5
                      )
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _pill(String label, AppTheme appTheme) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: appTheme.editorPageToolSelectedBgColor.withAlpha(150),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 11,
          color: appTheme.selectScreenCardTextColor
        )
      ),
    );
  }

  Widget _buildReadme(AppTheme appTheme) {
    if (_loading) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 24),
        child: Center(child: CircularProgressIndicator()),
      );
    }

    final readme = _readme;
    if (readme == null || readme.trim().isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 16),
        child: Text(
          'No README available for this extension.',
          style: TextStyle(
              color: appTheme.selectScreenCardTextColor.withAlpha(140),
              fontStyle: FontStyle.italic),
        ),
      );
    }

    final body = MarkdownBlock(
      selectable: false,
      config: appTheme.isDark
        ? MarkdownConfig.darkConfig.copy(
            configs: [
              PConfig(
                textStyle: TextStyle(
                  color: appTheme.selectScreenCardTextColor,
                ),
              ),
              PreConfig(
                language: 'bash',
                styleNotMatched: TextStyle(
                  color: appTheme.selectScreenCardTextColor,
                  fontFamily: 'monospace',
                ),
                decoration: BoxDecoration(
                  color: appTheme.scaffoldBg,
                  borderRadius: .circular(10)
                )
              )
            ],
          )
        : MarkdownConfig.defaultConfig,
      data: readme
    );

    if (_expanded) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          body,
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              onPressed: () => setState(() => _expanded = false),
              child: Text(
                'Show less',
                style: TextStyle(
                  color: Colors.blue.shade600
                ),
              ),
            ),
          ),
        ],
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          height: 160,
          child: ClipRect(
            child: OverflowBox(
              alignment: Alignment.topCenter,
              maxHeight: double.infinity,
              child: body,
            ),
          ),
        ),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton(
            onPressed: () => setState(() => _expanded = true),
            child: Text(
              'Read more',
              style: TextStyle(
                color: Colors.blue.shade600
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _ExtensionAction extends StatelessWidget {
  final Extension ext;
  final ExtensionManager manager;
  final AppTheme appTheme;
  final bool fullWidth;
  final bool enabled;

  const _ExtensionAction({
    required this.ext,
    required this.manager,
    required this.appTheme,
    this.fullWidth = false,
    this.enabled = true,
  });

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: Listenable.merge([manager.installedIds, manager.installedCommits, manager.busyIds]),
      builder: (context, _) {
        final installed = manager.installedIds.value.contains(ext.id);
        final busy = manager.busyIds.value.contains(ext.id);

        Widget button;
        if (busy) {
          button = FilledButton.icon(
            onPressed: null,
            icon: const SizedBox(
              width: 16, height: 16,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
            label: const Text('Installing…'),
          );
        } else if(installed && manager.hasUpdate(ext)) {
          button = FilledButton.icon(
            style: FilledButton.styleFrom(
              backgroundColor: Colors.amber.shade700,
              foregroundColor: Colors.black,
              shape: RoundedRectangleBorder(borderRadius: .circular(8)),
            ),
            onPressed: enabled
              ? () => _run(
                  context,
                  () => manager.installExtension(ext),
                  'Updated ${ext.name}',
                )
              : null,
            icon: const Icon(Icons.system_update_alt),
            label: Text('Update to ${ExtensionManager.shortCommit(ext.latestCommit)}'),
          );
        } else if (installed) {
          button = OutlinedButton.icon(
            style: OutlinedButton.styleFrom(
              side: BorderSide(color: Colors.red.shade900),
              backgroundColor: Colors.red.withAlpha(18),
              shape: RoundedRectangleBorder(borderRadius: .circular(8)),
            ),
            onPressed: () async {
              if (!await _confirmUninstall(context, ext, appTheme) && !context.mounted) return;
              await _run(
                context,
                () => manager.uninstallExtension(ext.id),
                'Uninstalled ${ext.name}',
              );
            },
            icon: const Icon(Icons.delete_outline, color: Colors.red),
            label: Text('Uninstall', style: TextStyle(color: Colors.grey[400])),
          );
        } else {
          button = FilledButton.icon(
            style: FilledButton.styleFrom(
              backgroundColor: Colors.blue.shade700,
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(borderRadius: .circular(8)),
            ),
            onPressed: enabled
                ? () => _run(
                      context,
                      () => manager.installExtension(ext),
                      'Installed ${ext.name}',
                    )
                : null,
            icon: const Icon(Icons.download),
            label: const Text('Install'),
          );
        }

        return fullWidth ? SizedBox(width: double.infinity, child: button) : button;
      },
    );
  }

  Future<void> _run(
    BuildContext context,
    Future<void> Function() action,
    String success,
  ) async {
    try {
      await action();
      ExtensionManager.showInfoMessage(success);
    } catch (e) {
      ExtensionManager.showErrorMessage("Failed: $e");
    }
  }
}

class _InstallLogPanel extends StatefulWidget {
  const _InstallLogPanel({
    required this.extId,
    required this.manager,
    required this.appTheme,
  });

  final String extId;
  final ExtensionManager manager;
  final AppTheme appTheme;

  @override
  State<_InstallLogPanel> createState() => _InstallLogPanelState();
}

class _InstallLogPanelState extends State<_InstallLogPanel> {
  final _scrollController = ScrollController();

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  void _autoScroll() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scrollController.hasClients) return;
      final pos = _scrollController.position;
      // Only auto-scroll if the user is already near the bottom,
      // so scrolling up to read older lines isn't yanked back.
      if (pos.pixels >= pos.maxScrollExtent - 40) {
        pos.jumpTo(pos.maxScrollExtent);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final log = widget.manager.installLogFor(widget.extId);

    return ValueListenableBuilder<List<String>>(
      valueListenable: log,
      builder: (context, lines, _) {
        _autoScroll();

        return Container(
          height: 220,
          margin: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: const Color(0xFF0D1117),          // GitHub-Actions-ish dark
            borderRadius: BorderRadius.circular(6),
            border: Border.all(color: Colors.white12),
          ),
          child: lines.isEmpty
              ? Center(
                  child: Text(
                    'Waiting for output…',
                    style: TextStyle(
                      color: Colors.grey[600],
                      fontSize: 12,
                      fontFamily: 'monospace',
                    ),
                  ),
                )
              : SingleChildScrollView(
                  controller: _scrollController,
                  child: SelectableText(
                    lines.join('\n'),
                    style: TextStyle(
                      color: Colors.green[300],
                      fontSize: 11,
                      fontFamily: 'monospace',
                      height: 1.45,
                    ),
                  ),
                ),
        );
      },
    );
  }
}

Future<bool> _confirmUninstall(
  BuildContext context,
  Extension ext,
  AppTheme appTheme,
) async {
  final result = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      backgroundColor: appTheme.selectScreenCardsBg,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      title: Text(
        'Uninstall ${ext.name}?',
        style: TextStyle(color: appTheme.selectScreenCardTextColor),
      ),
      content: Text(
        'Are you sure you want to uninstall this extension? This cannot be undone.',
        style: TextStyle(color: appTheme.selectScreenCardTextColor.withAlpha(200)),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(false),
          child: Text(
            'Cancel',
            style: TextStyle(color: appTheme.selectScreenCardTextColor.withAlpha(200)),
          ),
        ),
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: Colors.red.shade700,
            foregroundColor: Colors.white,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
          ),
          onPressed: () => Navigator.of(ctx).pop(true),
          child: const Text('Uninstall'),
        ),
      ],
    ),
  );
  return result ?? false;
}