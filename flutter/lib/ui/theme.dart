import 'package:material_ui/material_ui.dart';

class Palette {
  final bool dark;
  const Palette(this.dark);
  Color get canvas => dark ? const Color(0xff1b1b1b) : Colors.white;
  Color get panel => dark ? const Color(0xff141414) : const Color(0xfff7f7f7);
  Color get soft => dark ? const Color(0xff2b2b2b) : const Color(0xfff1f1f1);
  Color get selected =>
      dark ? const Color(0xff343434) : const Color(0xffe9e9e9);
  Color get ink => dark ? const Color(0xfff3f3f3) : const Color(0xff202020);
  Color get muted => dark ? const Color(0xffaaaaaa) : const Color(0xff686868);
  Color get line => dark ? const Color(0xff393939) : const Color(0xffe4e4e4);
  Color get success => dark ? const Color(0xff69d3a1) : const Color(0xff188456);
  Color get danger => dark ? const Color(0xffff9188) : const Color(0xffbd3737);
  TextStyle get caption => TextStyle(fontSize: 12, color: muted, height: 1.4);
  TextStyle get title =>
      TextStyle(fontSize: 17, color: ink, fontWeight: FontWeight.w600);
  TextStyle get heading => TextStyle(
    fontSize: 26,
    color: ink,
    fontWeight: FontWeight.w600,
    letterSpacing: -.8,
  );

  ThemeData get theme {
    final brightness = dark ? Brightness.dark : Brightness.light;
    final colors = ColorScheme.fromSeed(seedColor: ink, brightness: brightness)
        .copyWith(
          primary: ink,
          onPrimary: canvas,
          surface: canvas,
          onSurface: ink,
          onSurfaceVariant: muted,
          secondary: ink,
          outline: line,
          error: danger,
          surfaceTint: Colors.transparent,
          surfaceContainerHighest: soft,
          surfaceContainer: panel,
        );
    OutlineInputBorder outline(Color color) => OutlineInputBorder(
      borderSide: BorderSide(color: color),
      borderRadius: BorderRadius.circular(13),
    );
    return ThemeData(
      brightness: brightness,
      colorScheme: colors,
      scaffoldBackgroundColor: canvas,
      fontFamilyFallback: const [
        'Microsoft YaHei UI',
        'PingFang SC',
        'Noto Sans CJK SC',
      ],
      dividerColor: line,
      dividerTheme: DividerThemeData(color: line, thickness: 1, space: 1),
      hoverColor: ink.withValues(alpha: .045),
      splashFactory: NoSplash.splashFactory,
      inputDecorationTheme: InputDecorationThemeData(
        isDense: true,
        filled: true,
        fillColor: canvas,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 15,
          vertical: 15,
        ),
        border: outline(line),
        enabledBorder: outline(line),
        focusedBorder: outline(muted),
        hintStyle: TextStyle(color: muted, fontSize: 14),
        prefixIconColor: muted,
        suffixIconColor: muted,
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          minimumSize: const Size(64, 46),
          textStyle: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: canvas,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: canvas,
        shape: RoundedRectangleBorder(
          side: BorderSide(color: line),
          borderRadius: BorderRadius.circular(16),
        ),
      ),
    );
  }
}

extension ColorsOf on BuildContext {
  Palette get ui => Palette(Theme.of(this).brightness == Brightness.dark);
  Color get accent => Theme.of(this).colorScheme.primary;
  Color get highlight => accent == ui.ink
      ? (ui.dark ? const Color(0xff64b1ff) : const Color(0xff006cde))
      : accent;
  Color get selectionTint => accent == ui.ink
      ? ui.selected
      : Color.alphaBlend(
          accent.withValues(alpha: ui.dark ? .21 : .12),
          ui.canvas,
        );
}
