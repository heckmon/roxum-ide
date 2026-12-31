import 'dart:async';
import 'dart:convert';
import 'package:material_ui/material_ui.dart';
import 'package:roxum/utils/extension_manager.dart';
import 'package:roxum/utils/themes.dart';
import 'package:zikzak_inappwebview/zikzak_inappwebview.dart';

class ExtensionWebView extends StatefulWidget {
  final String viewType;
  final String instanceId;
  final String? htmlPath;
  final AppTheme appTheme;
  final ExtensionManager extManager;

  const ExtensionWebView({
    super.key,
    required this.viewType,
    required this.instanceId,
    required this.htmlPath,
    required this.appTheme,
    required this.extManager,
  });

  @override
  State<ExtensionWebView> createState() => _ExtensionWebViewState();
}

class _ExtensionWebViewState extends State<ExtensionWebView> with AutomaticKeepAliveClientMixin {
  late final Future<String> _htmlFuture;
  InAppWebViewController? _web;
  StreamSubscription<dynamic>? _outbound;

  String get _key => '${widget.viewType}::${widget.instanceId}';

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    final htmlPath = widget.htmlPath;
    _htmlFuture = htmlPath == null
        ? Future.error(StateError('No webview HTML declared for ${widget.viewType}'))
        : widget.extManager.loadBundledHtml(htmlPath);

    _outbound = widget.extManager.webviewOutbound(_key).listen((msg) {
      _web?.evaluateJavascript(
        source: 'window.onRoxumMessage && window.onRoxumMessage(${jsonEncode(msg)});',
      );
    });
  }

  @override
  void dispose() {
    _outbound?.cancel();
    super.dispose();
  }

  bool _isAllowedUrl(WebUri? uri) {
    final s = uri?.toString() ?? 'about:blank';
    return s == 'about:blank' || s.startsWith('data:');
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return FutureBuilder<String>(
      future: _htmlFuture,
      builder: (context, snapshot) {
        if (snapshot.hasError) return _errorView(snapshot.error.toString());
        if (!snapshot.hasData) {
          return const Center(child: CircularProgressIndicator(strokeWidth: 2.2));
        }
        return InAppWebView(
          initialData: InAppWebViewInitialData(
            data: snapshot.data!,
            mimeType: 'text/html',
            encoding: 'utf-8',
            baseUrl: WebUri('about:blank'),
          ),
          initialSettings: InAppWebViewSettings(
            javaScriptEnabled: true,
            allowFileAccess: false,
            allowContentAccess: false,
            allowFileAccessFromFileURLs: false,
            allowUniversalAccessFromFileURLs: false,
            transparentBackground: true,
            supportZoom: false,
          ),
          onWebViewCreated: (controller) => _web = controller,
          onLoadStop: (controller, url) {
            widget.extManager.webviewMessageFromPane(
              _key,
              jsonEncode({'type': 'ready'}),
            );
          },
          shouldOverrideUrlLoading: (controller, action) async {
            return _isAllowedUrl(action.request.url)
                ? NavigationActionPolicy.ALLOW
                : NavigationActionPolicy.CANCEL;
          },
        );
      },
    );
  }

  Widget _errorView(String error) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.extension_off, size: 40, color: Colors.grey),
            const SizedBox(height: 8),
            Text(
              'The extension did not provide a view.\n$error',
              textAlign: TextAlign.center,
              style: TextStyle(color: widget.appTheme.selectScreenCardTextColor),
            ),
          ],
        ),
      ),
    );
  }
}

class LazyPanel extends StatefulWidget {
  final bool active;
  final Widget child;
  const LazyPanel({super.key, required this.active, required this.child});

  @override
  State<LazyPanel> createState() => _LazyPanelState();
}

class _LazyPanelState extends State<LazyPanel> {
  bool _built = false;

  @override
  Widget build(BuildContext context) {
    if (widget.active) _built = true;
    return _built ? widget.child : const SizedBox.shrink();
  }
}