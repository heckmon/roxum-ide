import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';
import 'package:roxum/bloc/ui_bloc/ui_bloc.dart';
import 'package:roxum/utils/themes.dart';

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
          color: appTheme.selectScreenCardTextColor.withAlpha(150)
        ),
        child: CustomScrollView(
          slivers: [
            SliverAppBar(),
            SliverToBoxAdapter(
              child: Padding(
                padding: const .symmetric(horizontal: 10),
                child: TextField(
                  decoration: InputDecoration(
                    filled: true,
                    fillColor: appTheme.editorPageToolSelectedBgColor.withAlpha(100),
                    hintText: 'Search extensions in marketplace',
                    hintStyle: TextStyle(
                      color: appTheme.selectScreenCardTextColor.withAlpha(115),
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
                            color: appTheme.selectScreenCardTextColor.withAlpha(180),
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
                color: appTheme.editorPageToolSelectedBgColor.withAlpha(100),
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