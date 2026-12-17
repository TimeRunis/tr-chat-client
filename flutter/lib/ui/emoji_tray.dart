import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import 'theme.dart';

class EmojiTray extends StatefulWidget {
  const EmojiTray({
    super.key,
    required this.insert,
    required this.backspace,
    required this.stickers,
    required this.manage,
    required this.onFavorites,
  });
  final ValueChanged<String> insert;
  final VoidCallback backspace, onFavorites;
  final Widget stickers, manage;

  @override
  State<EmojiTray> createState() => _EmojiTrayState();
}

class _EmojiTrayState extends State<EmojiTray> {
  static final _icons = [
    '😀😃😄😁😆😅😂🤣🥲😊😇🙂🙃😉😌😍🥰😘😗😚😋😛😜🤪🤩🥳😎🤓🤗🤭🤫🤔🫡🤨😐😑😶🙄😏😣😥😮😯😴🥱🤤😒😓😔😕🫠😲🥺😭😤😡🤯😳🥵🥶😱😢😨😰🤧😷🤒🤕🤢🤮😵😈👻💀🤖😺😸😹😻😼😽🙀😿😾🙈🙉🙊',
    '👋🤚✋🖖👌🤌🤏✌️🤞🫰🤟🤘🤙👈👉👆👇☝️👍👎✊👊🤛🤜👏🙌🫶👐🤲🤝🙏💪✍️💅🤳👀👂👃🧠🙆🙅🙋🤦🤷💁🙇💃🕺🏃👨‍👩‍👧‍👦',
    '❤️🧡💛💚💙💜🖤🤍💕💔💖💞💯💢💥💫💦💨💬💤⭐🌟✨⚡🔥🌈☀️🌙☁️🌧️❄️☃️🌹🌸🌻🌱🍀🐱🐶🐭🐰🐼🐷🐸🐥🐟🐾🍎🍉🍒🍓🍋🍑🍔🍟🍕🍜🍚🍰🎂🍭☕🍵🧋🍻🥂🎈🎉🎁🎊🎵🎤🎧🎮⚽🏀🚀💡🔔📌✅❌❓❗',
  ].expand((s) => s.characters).toList();
  bool favorites = false;

  @override
  Widget build(BuildContext context) {
    final ui = context.ui;
    Widget tab(bool heart) => IconButton(
      tooltip: heart ? '收藏' : 'Emoji',
      style: IconButton.styleFrom(
        backgroundColor: favorites == heart ? ui.selected : null,
        foregroundColor: favorites == heart ? context.accent : ui.muted,
      ),
      onPressed: () {
        if (heart && !favorites) widget.onFavorites();
        setState(() => favorites = heart);
      },
      icon: Icon(heart ? LucideIcons.heart : LucideIcons.smile, size: 21),
    );
    return Material(
      color: ui.panel,
      borderRadius: BorderRadius.circular(18),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 8, 10, 4),
            child: Row(
              children: [
                tab(false),
                const SizedBox(width: 6),
                tab(true),
                const Spacer(),
                if (favorites)
                  widget.manage
                else
                  IconButton(
                    tooltip: '退格',
                    onPressed: widget.backspace,
                    icon: const Icon(LucideIcons.delete, size: 19),
                  ),
              ],
            ),
          ),
          Expanded(
            child: favorites
                ? widget.stickers
                : GridView.builder(
                    primary: false,
                    padding: const EdgeInsets.all(6),
                    gridDelegate:
                        const SliverGridDelegateWithMaxCrossAxisExtent(
                          maxCrossAxisExtent: 49,
                        ),
                    itemCount: _icons.length,
                    itemBuilder: (context, i) => InkWell(
                      borderRadius: BorderRadius.circular(10),
                      onTap: () => widget.insert(_icons[i]),
                      child: Center(
                        child: Text(
                          _icons[i],
                          textScaler: TextScaler.noScaling,
                          style: const TextStyle(fontSize: 26, height: 1.2),
                        ),
                      ),
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}
