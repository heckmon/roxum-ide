import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';
import 'package:roxum/bloc/ui_bloc/ui_bloc.dart';
import 'package:roxum/utils/themes.dart';

import '../../utils/dev_bridge.dart';
import 'extension_debugger.dart';

class ExtensionMarketplace extends StatefulWidget {
  const new({super.key});

  @override
  State<ExtensionMarketplace> createState() => _ExtensionMarketplaceState();
}

class _ExtensionMarketplaceState extends State<ExtensionMarketplace> {
  late final AppTheme appTheme;
  final List<String> categories = [
    'ALL', 'THEMES', 'ICON THEMES', 'LANGUAGE', 'TERMINAL'
  ];

  @override
  void initState() {
    appTheme = context.read<AppThemeCubit>().appTheme;
    super.initState();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: DefaultTextStyle(
        style: TextStyle(
          color: appTheme.selectScreenCardTextColor.withAlpha(180)
        ),
        child: CustomScrollView(
          slivers: [
            SliverAppBar(
              actions: [
                InkWell(
                  onTap: () => Navigator.of(context).push(
                    PageRouteBuilder(
                      pageBuilder: (context, animation, secondaryAnimation) {
                        final extManager = context.read<ExtensionCubit>().state.extManager;
                        return ExtensionDebugger(
                        bridge: DevBridge(
                          onInstall: (id, files) =>  extManager.installDevExtension(id, files),
                          onUnload: (id) => extManager.unloadDevExtension(id)
                        ),
                      );
                      },
                      transitionsBuilder: (
                        context,
                        animation,
                        secondaryAnimation,
                        child,
                      ) {
                        return SizeTransition(sizeFactor: animation, child: child);
                      },
                    ),
                  ),
                  child: Padding(
                    padding: const .only(right: 10),
                    child: Container(
                      padding: const .all(4),
                      decoration: BoxDecoration(
                        color: appTheme.editorPageToolSelectedBgColor.withAlpha(150),
                        border: Border.all(
                          color: appTheme.selectScreenCardTextColor.withAlpha(110)
                        ),
                        borderRadius: .circular(5)
                      ),
                      child: Text(
                        "Install Dev Extension",
                        style: TextStyle(
                          fontSize: 10,
                          color: appTheme.selectScreenCardTextColor.withAlpha(220)
                        ),
                      ),
                    ),
                  ),
                )
              ],
            ),
            SliverToBoxAdapter(
              child: Padding(
                padding: const .symmetric(horizontal: 10),
                child: TextField(
                  cursorColor: appTheme.selectScreenCardTextColor.withAlpha(200),
                  decoration: InputDecoration(
                    filled: true,
                    fillColor: appTheme.editorPageToolSelectedBgColor.withAlpha(100),
                    hintText: 'Search extensions in marketplace',
                    hintStyle: TextStyle(
                      color: appTheme.selectScreenCardTextColor.withAlpha(130),
                    ),
                    prefixIcon: Icon(Icons.search),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: .circular(20),
                      borderSide: BorderSide(
                        color: Colors.transparent
                      )
                    ),
                    border: OutlineInputBorder(
                      borderRadius: .circular(20),
                      borderSide: BorderSide(
                        color: Colors.transparent
                      )
                    ),
                  ),
                ),
              ),
            ),
            SliverToBoxAdapter(
              child: Padding(
                padding: const .symmetric(vertical: 8, horizontal: 10),
                child: SingleChildScrollView(
                  scrollDirection: .horizontal,
                  child: Row(
                    children: categories.map((item) => Card(
                      color: appTheme.editorPageToolSelectedBgColor.withAlpha(100),
                      shape: RoundedRectangleBorder(
                        borderRadius: .circular(6),
                        side: BorderSide(
                          color: appTheme.editorPageToolSelectedBgColor
                        )
                      ),
                      child: Padding(
                        padding: const .all(9.5),
                        child: Text(
                          item,
                          style: TextStyle(
                            color: appTheme.selectScreenCardTextColor.withAlpha(220),
                            fontSize: 10
                          ),
                        ),
                      ),
                    )).toList(),
                  ),
                ),
              ),
            ),
            SliverToBoxAdapter(
              child: Container(
                height: 50,
                padding: .symmetric(horizontal: 20),
                margin: .symmetric(vertical: 10),
                color: appTheme.editorPageToolSelectedBgColor.withAlpha(150),
                child: Align(
                  alignment: .centerLeft,
                  child: Text(
                    'SHOWING 0 EXTENSIONS',
                    style: TextStyle(
                      fontSize: 12
                    ),
                  )
                ),
              )  
            )
          ]
        ),
      ),
    );
  }
}