import 'dart:io';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import '../../bloc/ui_bloc/ui_bloc.dart';
import '../../utils/extension_manager.dart';
import '../../utils/themes.dart';

Widget extensionDrawerButton(
  BuildContext context,
  SidebarPanel panel, {
  required int index,
  required bool selected,
  required AppTheme appTheme,
}) {
  final color = selected
    ? appTheme.editorPageToolSelectedColor
    : appTheme.editorPageToolColor;

  final Widget icon = panel.iconPath != null
    ? SvgPicture.file(
      File(panel.iconPath!),
      height: 28,
      width: 28,
      placeholderBuilder: (_) => Icon(Icons.extension_outlined, size: 30, color: color),
      colorFilter: ColorFilter.mode(color, BlendMode.srcIn),
    )
    : Icon(Icons.extension_outlined, size: 30, color: color);

  return Tooltip(
    message: panel.title,
    child: drawerButtons(
      () => context.read<StackCubit>().updateIndex(index),
      icon,
      bgColor: selected
        ? appTheme.editorPageToolSelectedBgColor
        : Colors.transparent,
    ),
  );
}

Widget drawerButtons(
  VoidCallback onPressed,
  dynamic icon, {
  Color color = const Color(0xff6d6d6d),
  Color bgColor = Colors.transparent,
  EdgeInsets? padding,
}) {
  final isMaterialIcon = icon is IconData;
  final isFontAwesomeIcon = icon is FaIconData;
  return Padding(
    padding: const EdgeInsets.symmetric(vertical: 15),
    child: Container(
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: const BorderRadius.all(Radius.circular(10)),
      ),
      padding: padding ?? EdgeInsets.symmetric(
        horizontal: isMaterialIcon || isFontAwesomeIcon ? 4 : 2.5,
        vertical: isMaterialIcon || isFontAwesomeIcon ? 5 : 8,
      ),
      child: IconButton(
        onPressed: onPressed,
        icon: isMaterialIcon
          ? Icon(icon, color: color, size: 35)
          : isFontAwesomeIcon
            ? FaIcon(icon, color: color, size: 30)
            : (icon is Widget ? icon : Icon(Icons.help_outline, color: color)),
      ),
    ),
  );
}

Widget fileTiles(
  VoidCallback onPressed,
  String text,
  dynamic icon,
  bool isDark, {
  double val = 0,
}) {
  return Padding(
    padding: const EdgeInsets.only(left: 15),
    child: ListTile(
      onTap: onPressed,
      title: Text(
        text,
        style: TextStyle(
          color: isDark
            ? const Color.fromARGB(255, 118, 180, 234)
            : const Color.fromARGB(255, 20, 107, 183),
          fontWeight: isDark ? FontWeight.w300 : FontWeight.w400,
        ),
      ),
      leading: Padding(
        child: icon,
        padding: EdgeInsets.only(left: val),
      ),
      iconColor: const Color.fromARGB(255, 29, 107, 176),
    ),
  );
}

Widget settingsDivider = Divider(
  thickness: 0.4,
  indent: 18,
  endIndent: 18,
  color: Colors.grey,
);

Widget settingsType(String type, bool isDark) => Padding(
  padding: const EdgeInsets.symmetric(vertical: 15, horizontal: 15),
  child: Text(
    type,
    style: TextStyle(color: Color(isDark ? 0xffacc3fc : 0xff181a26)),
  ),
);

dynamic settingsTile(
  VoidCallback? onPressed,
  String title,
  dynamic icon,
  bool isDark, {
  String? subTitle,
  Widget? trailing,
  bool isEnabled = true,
}) {
  return ListTile(
    enabled: isEnabled,
    minVerticalPadding: 13,
    dense: true,
    onTap: onPressed,
    leading: icon,
    trailing: trailing,
    title: Text(
      title,
      style: TextStyle(
        fontSize: 17.5,
        fontWeight: isDark ? FontWeight.w400 : FontWeight.w500,
        color: isDark
          ? Colors.grey[400]
          : const Color.fromARGB(255, 93, 93, 93),
      ),
    ),
    subtitle: subTitle != null
      ? Padding(
        padding: const EdgeInsets.only(top: 1),
        child: Text(
          subTitle,
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: isDark ? FontWeight.w400 : FontWeight.w500,
            color: isDark
              ? Colors.grey
              : const Color.fromARGB(255, 93, 93, 93),
          ),
        ),
      )
    : null,
  );
}

Widget drawerTile(VoidCallback onPressed, String title, dynamic icon) {
  return ListTile(onTap: onPressed, title: Text(title), leading: icon);
}

Widget projectTile(
  String projectName,
  String projectDetails,
  icon,
  Color cardBg,
  VoidCallback onTap, {
  Widget? trailing,
}) {
  return Padding(
    padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 3),
    child: Card(
      color: cardBg,
      child: ListTile(
        onTap: onTap,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.all(Radius.circular(10)),
        ),
        leading: icon,
        title: Text(projectName),
        subtitle: Text(
          projectDetails,
          style: const TextStyle(color: Colors.grey),
        ),
        trailing: trailing,
      ),
    ),
  );
}

Widget settingsTextField(
  TextEditingController controller,
  IconData icon,
  String labelText,
  Color labelColor,
  String? hintText,
  String? Function(String?) validator,
  [
    bool obscure = false,
    void Function(String)? onChanged
  ]
){
  return TextFormField(
    controller: controller,
    onChanged: onChanged,
    style: TextStyle(
      color: labelColor
    ),
    obscureText: obscure,
    cursorColor: Colors.lightBlue,
    decoration: InputDecoration(
      prefixIcon: Icon(icon, color: Color(0xff007acc)),
      hintStyle: TextStyle(
        color: labelColor.withAlpha(150),
        fontStyle: FontStyle.italic,
        fontSize: 12
      ),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(5),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(5),
        borderSide: BorderSide(
          color: Color(0xff007acc),
          width: 2,
        )
      ),
      hintText: hintText,
      labelText: labelText,
      labelStyle: TextStyle(
        color: labelColor.withAlpha(150),
        fontSize: 15
      ),
    ),
    validator: validator,
  );
}

Widget copyArea(
  BuildContext context,
  AppTheme appTheme,
  String text,
  double height
) => Container(
  height: height,
    width: 350,
    decoration: BoxDecoration(
      color: appTheme.scaffoldBg,
      border: .all(
        color: appTheme.selectScreenCardTextColor.withAlpha(120),
        width: 1
      ),
      borderRadius: .circular(6)
    ),
  child: Stack(
    children: [
      Padding(
        padding: const EdgeInsets.only(right: 35, top: 15, left: 10),
        child: Text(
          text,
          style: TextStyle(
            fontFamily: "monospace",
            fontSize: 14
          )
        ),
      ),
      Positioned(
        right: 0,
        top: 0,
        child: IconButton(
          onPressed: () async{
            await Clipboard.setData(
              ClipboardData(text: text)
            );
            if(context.mounted){
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(
                  content: Text('Copied to clipboard'),
                  duration: Duration(seconds: 2),
                ),
              );
            }
          },
          icon: Icon(
            Icons.copy,
            color: appTheme.selectScreenCardTextColor.withAlpha(200)
          )
        ),
      )
    ]
  ),
);