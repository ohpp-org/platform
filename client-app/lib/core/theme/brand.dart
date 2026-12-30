import 'package:flutter/material.dart';
import 'package:ohpp_client/shared/providers/auth_provider.dart';

import '../edition.dart';

export '../edition.dart' show hosted;

const productName = hosted ? 'Saysoh' : 'Participation';

class Operator extends InheritedWidget {
  final String origin;
  final Future<bool> Function(String) select;
  final void Function(String) restart;
  const Operator({
    required this.origin,
    required this.select,
    required this.restart,
    required super.child,
    super.key,
  });

  static Operator? of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<Operator>();
  @override
  bool updateShouldNotify(Operator oldWidget) => oldWidget.origin != origin;
}

String providerLabel(BuildContext context) {
  final address = Operator.of(context)?.origin ?? providerOrigin;
  if (address != providerOrigin) return address;
  const name = String.fromEnvironment('PROVIDER_NAME');
  return name.trim().isEmpty
      ? providerOrigin
      : '${name.trim()} · $providerOrigin';
}

class Brand extends StatelessWidget {
  const Brand({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (hosted) {
      return Align(
        alignment: Alignment.centerLeft,
        widthFactor: 1,
        child: Image.asset(
          theme.brightness == Brightness.dark
              ? 'assets/images/saysoh-dark.png'
              : 'assets/images/saysoh.png',
          width: 132,
          height: 32,
          semanticLabel: productName,
        ),
      );
    }
    return Text(
      productName,
      style: theme.textTheme.titleLarge?.copyWith(
        fontWeight: FontWeight.w800,
        letterSpacing: -0.7,
      ),
    );
  }
}

class SurfaceCard extends StatelessWidget {
  final Widget child;
  const SurfaceCard({super.key, required this.child});
  @override
  Widget build(BuildContext context) => Card(
    margin: EdgeInsets.zero,
    child: Padding(padding: const EdgeInsets.all(20), child: child),
  );
}

class AboutProvider extends StatelessWidget {
  const AboutProvider({super.key, this.showAddress = true});
  final bool showAddress;
  @override
  Widget build(BuildContext context) => Wrap(
    alignment: WrapAlignment.spaceBetween,
    crossAxisAlignment: WrapCrossAlignment.center,
    children: [
      if (!hosted && showAddress)
        Text(
          'Provider · ${providerLabel(context)}',
          style: Theme.of(context).textTheme.bodySmall,
        ),
      TextButton(
        onPressed:
            () => showDialog<void>(
              context: context,
              builder:
                  (context) => AlertDialog(
                    scrollable: true,
                    title: const Brand(),
                    content: Text(
                      hosted
                          ? 'Saysoh uses the Open Human Participation Protocol (OHPP) so different services can ask you questions in one app. This app connects only to Saysoh.\n\n'
                              'Saysoh records replies. Each service decides what happens next. OHPP is an open standard. It doesn’t run or certify Saysoh.\n\n'
                              'Saysoh server · $providerOrigin'
                          : 'Your provider is ${providerLabel(context)}.\n\n'
                              'The Open Human Participation Protocol (OHPP) lets services ask questions through compatible providers. '
                              'You can choose another provider and link your services there.\n\n'
                              'Your provider records replies. Each service decides what happens next. OHPP does not operate this app or certify your provider.',
                    ),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.pop(context),
                        child: const Text('Close'),
                      ),
                    ],
                  ),
            ),
        child: const Text('About $productName'),
      ),
    ],
  );
}
