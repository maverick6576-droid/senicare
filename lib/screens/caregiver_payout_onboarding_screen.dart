import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:senicare/core/stripe_service.dart';
import 'package:senicare/core/theme.dart';
import 'package:senicare/core/user_facing_error_mapper.dart';
import 'package:senicare/widgets/custom_snackbar.dart';
import 'package:webview_flutter/webview_flutter.dart';

/// Pantalla in-app de alta y gestión bancaria para cuidadores.
///
/// Combina una pantalla puente empática (explicando la seguridad y el cifrado
/// bancario) con el componente embebido de Stripe Connect alojado con la
/// estética oficial de SeniCare para evitar sacar al cuidador a un navegador
/// externo genérico.
class CaregiverPayoutOnboardingScreen extends StatefulWidget {
  final String accountId;
  final String mode; // 'onboarding' | 'dashboard'
  final bool skipIntro;

  const CaregiverPayoutOnboardingScreen({
    super.key,
    required this.accountId,
    this.mode = 'onboarding',
    this.skipIntro = false,
  });

  @override
  State<CaregiverPayoutOnboardingScreen> createState() =>
      _CaregiverPayoutOnboardingScreenState();
}

class _CaregiverPayoutOnboardingScreenState
    extends State<CaregiverPayoutOnboardingScreen> {
  static const String _embeddedHostUrl =
      'https://senicare-3342d.web.app/cobros-onboarding';

  bool _showEmbeddedForm = false;
  bool _isLoadingSession = false;
  bool _isPageLoading = true;
  String? _errorMessage;
  WebViewController? _webViewController;

  @override
  void initState() {
    super.initState();
    if (widget.skipIntro || widget.mode == 'dashboard') {
      _startEmbeddedFlow();
    }
  }

  Future<void> _startEmbeddedFlow() async {
    if (_isLoadingSession) return;
    setState(() {
      _isLoadingSession = true;
      _errorMessage = null;
    });

    if (kIsWeb) {
      try {
        await StripeService.launchOnboarding(
          widget.accountId,
          mode: widget.mode,
        );
        if (mounted) Navigator.of(context).pop(true);
      } catch (e) {
        if (mounted) {
          setState(() {
            _isLoadingSession = false;
            _errorMessage = UserFacingErrorMapper.toSpanishMessage(e);
          });
        }
      }
      return;
    }

    try {
      final session = await StripeService.createConnectAccountSession(
        widget.accountId,
        mode: widget.mode,
      );
      final pk = StripeService.publishableKey;
      final cs = session['clientSecret'] ?? '';
      final component = session['component'] ?? 'account-onboarding';

      if (pk.isEmpty || cs.isEmpty) {
        throw StateError('No se pudo preparar la sesión segura de cobros.');
      }

      final fragment = Uri(
        queryParameters: {
          'pk': pk,
          'cs': cs,
          'c': component,
        },
      ).query;
      final uri = Uri.parse('$_embeddedHostUrl#$fragment');

      final controller = WebViewController()
        ..setJavaScriptMode(JavaScriptMode.unrestricted)
        ..setBackgroundColor(const Color(0xFFF7FAF9))
        ..addJavaScriptChannel(
          'SeniCareBridge',
          onMessageReceived: (JavaScriptMessage msg) {
            _handleBridgeMessage(msg.message);
          },
        )
        ..setNavigationDelegate(
          NavigationDelegate(
            onPageStarted: (_) {
              if (mounted) setState(() => _isPageLoading = true);
            },
            onPageFinished: (_) {
              if (mounted) setState(() => _isPageLoading = false);
            },
            onNavigationRequest: (NavigationRequest request) {
              if (request.url.contains('cobros-onboarding?done=1') ||
                  request.url.contains('stripe=return')) {
                if (mounted) Navigator.of(context).pop(true);
                return NavigationDecision.prevent;
              }
              return NavigationDecision.navigate;
            },
            onWebResourceError: (WebResourceError error) {
              if (error.isForMainFrame == true && mounted) {
                setState(() {
                  _isPageLoading = false;
                  _errorMessage =
                      'No pudimos cargar el formulario seguro. Comprueba tu conexión o prueba la vista alternativa.';
                });
              }
            },
          ),
        )
        ..loadRequest(uri);

      if (!mounted) return;
      setState(() {
        _webViewController = controller;
        _showEmbeddedForm = true;
        _isLoadingSession = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isLoadingSession = false;
        _errorMessage = UserFacingErrorMapper.toSpanishMessage(
          e,
          fallback:
              'No pudimos abrir el formulario embebido. Puedes intentarlo de nuevo o abrir la vista segura alternativa.',
        );
      });
    }
  }

  void _handleBridgeMessage(String raw) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map && decoded['event'] == 'onboarding_exit') {
        if (mounted) Navigator.of(context).pop(true);
        return;
      }
      if (decoded is Map && decoded['event'] == 'onboarding_error') {
        final detail = (decoded['detail'] ?? '').toString();
        if (mounted) {
          setState(() {
            _errorMessage = detail.isNotEmpty
                ? detail
                : 'Ocurrió un error al cargar el formulario de cobros.';
            _showEmbeddedForm = false;
          });
        }
      }
    } catch (_) {
      if (raw == 'onboarding_exit' && mounted) {
        Navigator.of(context).pop(true);
      }
    }
  }

  Future<void> _openFallbackInAppBrowser() async {
    try {
      await StripeService.launchOnboarding(
        widget.accountId,
        mode: widget.mode,
      );
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      if (mounted) {
        CustomSnackBar.show(
          context,
          message: UserFacingErrorMapper.toSpanishMessage(e),
          type: SnackBarType.error,
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final isManagement = widget.mode == 'dashboard';
    return Scaffold(
      backgroundColor: const Color(0xFFF7FAF9),
      appBar: AppBar(
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.white,
        elevation: 0.5,
        leading: IconButton(
          icon: const Icon(Icons.close, color: AppTheme.textPrimary),
          tooltip: 'Cerrar',
          onPressed: () => Navigator.of(context).pop(_showEmbeddedForm),
        ),
        title: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.verified_user_rounded,
              color: AppTheme.primary,
              size: 20,
            ),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                isManagement
                    ? 'Tu cuenta bancaria · SeniCare'
                    : 'Cobros seguros · SeniCare',
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  color: AppTheme.textPrimary,
                ),
              ),
            ),
          ],
        ),
        actions: [
          if (_showEmbeddedForm)
            TextButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text(
                'Listo',
                style: TextStyle(
                  fontWeight: FontWeight.w700,
                  color: AppTheme.primary,
                ),
              ),
            ),
        ],
      ),
      body: SafeArea(
        child: _showEmbeddedForm && _webViewController != null
            ? Stack(
                children: [
                  WebViewWidget(controller: _webViewController!),
                  if (_isPageLoading)
                    const LinearProgressIndicator(
                      color: AppTheme.primary,
                      backgroundColor: Color(0xFFD9EFEA),
                    ),
                ],
              )
            : _buildTrustIntroView(isManagement),
      ),
    );
  }

  Widget _buildTrustIntroView(bool isManagement) {
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 24, 20, 32),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Center(
            child: Container(
              width: 72,
              height: 72,
              decoration: BoxDecoration(
                color: const Color(0xFFEBF7F4),
                borderRadius: BorderRadius.circular(22),
              ),
              child: const Icon(
                Icons.account_balance_rounded,
                size: 36,
                color: AppTheme.primary,
              ),
            ),
          ),
          const SizedBox(height: 18),
          Text(
            isManagement
                ? 'Gestiona tu cuenta bancaria'
                : 'Recibe tus cobros directo en tu banco',
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 23,
              fontWeight: FontWeight.w800,
              color: AppTheme.textPrimary,
              height: 1.2,
            ),
          ),
          const SizedBox(height: 10),
          const Text(
            'Todo el proceso se realiza aquí dentro de SeniCare, sin salir de la aplicación y en menos de 2 minutos.',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 15,
              color: AppTheme.textSecondary,
              height: 1.45,
            ),
          ),
          const SizedBox(height: 24),
          _buildTrustCard(
            icon: Icons.lock_rounded,
            title: 'Cifrado bancario con Stripe',
            subtitle:
                'Usamos la misma infraestructura bancaria de Amazon y Glovo. SeniCare nunca ve ni almacena tus claves bancarias.',
          ),
          const SizedBox(height: 12),
          _buildTrustCard(
            icon: Icons.bolt_rounded,
            title: 'Datos pre-rellenados para ir más rápido',
            subtitle:
                'Ya hemos completado tu perfil profesional; solo tendrás que confirmar tu identidad y el IBAN donde quieres cobrar.',
          ),
          const SizedBox(height: 12),
          _buildTrustCard(
            icon: Icons.payments_rounded,
            title: 'Cobros automáticos y transparentes',
            subtitle:
                'Sabrás exactamente cuánto cobras neto antes de aceptar cada servicio, con transferencias puntuales a tu cuenta.',
          ),
          if (_errorMessage != null) ...[
            const SizedBox(height: 18),
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: const Color(0xFFFEF2F2),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: const Color(0xFFFECACA)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _errorMessage!,
                    style: const TextStyle(
                      color: Color(0xFF991B1B),
                      fontSize: 13.5,
                      height: 1.4,
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextButton.icon(
                    onPressed: _openFallbackInAppBrowser,
                    icon: const Icon(Icons.open_in_browser, size: 18),
                    label: const Text('Abrir en vista segura alternativa'),
                    style: TextButton.styleFrom(
                      foregroundColor: AppTheme.primary,
                      padding: EdgeInsets.zero,
                    ),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 28),
          SizedBox(
            height: 54,
            child: ElevatedButton.icon(
              onPressed: _isLoadingSession ? null : _startEmbeddedFlow,
              icon: _isLoadingSession
                  ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(
                        strokeWidth: 2.2,
                        color: Colors.white,
                      ),
                    )
                  : const Icon(Icons.shield_outlined, size: 20),
              label: Text(
                _isLoadingSession
                    ? 'Preparando entorno seguro...'
                    : 'Continuar dentro de SeniCare',
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                ),
              ),
              style: ElevatedButton.styleFrom(
                backgroundColor: AppTheme.primary,
                foregroundColor: Colors.white,
                elevation: 0,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16),
                ),
              ),
            ),
          ),
          const SizedBox(height: 12),
          const Text(
            'Proceso protegido por normativa bancaria europea PSD2',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 12.5,
              color: AppTheme.textSecondary,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTrustCard({
    required IconData icon,
    required String title,
    required String subtitle,
  }) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 42,
            height: 42,
            decoration: BoxDecoration(
              color: const Color(0xFFEBF7F4),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Icon(icon, color: AppTheme.primary, size: 22),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: AppTheme.textPrimary,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  subtitle,
                  style: const TextStyle(
                    fontSize: 13.5,
                    color: AppTheme.textSecondary,
                    height: 1.4,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
