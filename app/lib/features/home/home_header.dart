import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/build_info.dart';
import '../../core/routing/routes.dart';
import '../../core/widgets/common.dart';
import '../../core/widgets/pill_buttons.dart';
import 'update_chip.dart';

/// One header for the empty and populated library.
class HomeHeader extends StatelessWidget {
  const HomeHeader({super.key});

  @override
  Widget build(BuildContext context) {
    final logo = Semantics(header: true, child: const PeelLogo());
    return Row(
      children: [
        if (showTestLab)
          GestureDetector(
            onLongPress: () => context.push(Routes.lab),
            child: logo,
          )
        else
          logo,
        const SizedBox(width: 8),
        const Expanded(
          child: Align(alignment: Alignment.centerRight, child: UpdateChip()),
        ),
        RoundIconButton(
          icon: Icons.settings_outlined,
          tooltip: 'Settings',
          onPressed: () => context.push(Routes.settings),
        ),
      ],
    );
  }
}
