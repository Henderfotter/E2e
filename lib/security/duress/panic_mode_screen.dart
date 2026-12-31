import 'package:material_ui/material_ui.dart';

import '../../theme/gost_theme.dart';

/// Panic Mode remains deliberately unavailable until the recovery path has
/// passed physical second-device restore and failure-injection validation.
/// This screen exposes the gate and its requirements without registering a
/// panic PIN or offering a destructive action.
class PanicModeScreen extends StatelessWidget {
  const PanicModeScreen({super.key});

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Panic Mode')),
        body: SafeArea(
          child: ListView(
            padding: const EdgeInsets.all(24),
            children: [
              const Icon(
                Icons.shield_outlined,
                size: 56,
                color: GostTheme.accent,
              ),
              const SizedBox(height: 18),
              Text(
                'Panic Mode är inte aktiverat',
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.titleLarge,
              ),
              const SizedBox(height: 12),
              const Text(
                'Gost aktiverar inte en destruktiv panikfunktion förrän en Safety Recovery-backup har återställts och verifierats på en annan fysisk enhet.',
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 24),
              const _GateItem(
                title: 'Separat decoy-profil',
                detail:
                    'Decoy-PIN öppnar en lokal profil utan att starta Supabase, Signal eller reläanslutning.',
                complete: true,
              ),
              const _GateItem(
                title: 'Krypterad Safety Recovery',
                detail:
                    'Återställningsnyckeln är separat från inloggnings-PIN och Signal-identiteten. Backend är ännu inte driftsatt.',
                complete: false,
              ),
              const _GateItem(
                title: 'Återställning på en andra enhet',
                detail:
                    'Kräver fysisk verifiering av att profildata kan återställas och att nya Signal-nycklar publiceras säkert.',
                complete: false,
              ),
              const _GateItem(
                title: 'Fel- och avbrottstester',
                detail:
                    'Återställning och lokal rensning måste tåla avbrott utan att lämna en falskt lyckad status.',
                complete: false,
              ),
              const SizedBox(height: 24),
              const Divider(),
              const SizedBox(height: 12),
              const Text(
                'Viktig begränsning',
                style: TextStyle(fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 8),
              const Text(
                'Lokal rensning kan inte radera meddelandekopior hos mottagare, skärmbilder, operativsystemets säkerhetskopior eller serverloggar. Rensning av ett fjärrkonto är en separat åtgärd.',
              ),
              const SizedBox(height: 20),
              const OutlinedButton(
                onPressed: null,
                child: Text('Panikfunktion ej tillgänglig'),
              ),
            ],
          ),
        ),
      );
}

class _GateItem extends StatelessWidget {
  const _GateItem({
    required this.title,
    required this.detail,
    required this.complete,
  });

  final String title;
  final String detail;
  final bool complete;

  @override
  Widget build(BuildContext context) => ListTile(
        contentPadding: EdgeInsets.zero,
        leading: Icon(
          complete ? Icons.check_circle_outline : Icons.pending_outlined,
          color: complete ? GostTheme.accent : GostTheme.muted,
        ),
        title: Text(title),
        subtitle: Text(detail),
      );
}
