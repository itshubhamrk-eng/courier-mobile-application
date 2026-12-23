import 'package:flutter/material.dart';

/// The Ambox logo on the navy splash and sign-in screens. The picture is transparent and
/// made for dark backgrounds: its lettering is white, so it does not show on white.
class AppLogo extends StatelessWidget {
  const AppLogo({super.key, this.width = 240});

  final double width;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: width,
    child: AspectRatio(
      // Fixed, so the page does not jump when the picture arrives.
      aspectRatio: 900 / 582,
      child: Image.asset('assets/images/ambox_logo.png', semanticLabel: 'Ambox', filterQuality: FilterQuality.medium),
    ),
  );
}
