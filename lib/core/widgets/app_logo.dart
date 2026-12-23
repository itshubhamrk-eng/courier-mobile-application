import 'package:flutter/material.dart';

/// The Ambox logo on the white splash and sign-in screens. The picture is transparent
/// and maroon, so it needs a light background.
class AppLogo extends StatelessWidget {
  const AppLogo({super.key, this.width = 240});

  final double width;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: width,
    child: AspectRatio(
      // Fixed, so the page does not jump when the picture arrives.
      aspectRatio: 900 / 568,
      child: Image.asset('assets/images/ambox_logo.png', semanticLabel: 'Ambox', filterQuality: FilterQuality.medium),
    ),
  );
}
