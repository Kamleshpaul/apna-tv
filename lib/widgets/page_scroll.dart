import 'package:flutter/material.dart';

/// Whether the screen is as low as that of a phone on its side.
bool isLow(BuildContext context) => MediaQuery.sizeOf(context).height < 500;

/// A page with [header] above [body]. On a low screen the header would leave no room, so there it
/// scrolls away with the body.
class PageScroll extends StatelessWidget {
  const PageScroll({super.key, required this.header, required this.body});
  final Widget header;
  final Widget body;

  @override
  Widget build(BuildContext context) => isLow(context)
      ? NestedScrollView(
          headerSliverBuilder: (_, _) => [SliverToBoxAdapter(child: header)],
          body: body,
        )
      : Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            header,
            Expanded(child: body),
          ],
        );
}
