import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'agaah_station_screen.dart';

/// Single Unicode letter check (cached; do not recreate per character).
final RegExp _unicodeLetterOnly = RegExp(r'^\p{L}$', unicode: true);

/// Ensures a valid session and returns the authenticated user id.
/// Refreshes expired sessions when possible; otherwise signs in anonymously.
/// Must run after [Supabase.initialize] (see `main.dart`).
Future<String> ensureAnonymousSession() async {
  final auth = Supabase.instance.client.auth;

  var session = auth.currentSession;
  if (session != null && !session.isExpired) {
    final userId = auth.currentUser?.id;
    if (userId != null) {
      debugPrint('User ID: $userId');
      debugPrint(
        '[Induction] Valid existing session (connection live), '
        'isExpired=false',
      );
      return userId;
    }
  }

  if (session != null && session.isExpired) {
    try {
      await auth.refreshSession();
      session = auth.currentSession;
      final userId = auth.currentUser?.id;
      if (session != null &&
          !session.isExpired &&
          userId != null) {
        debugPrint('User ID: $userId');
        debugPrint('[Induction] Session refreshed (connection live)');
        return userId;
      }
    } catch (e, st) {
      debugPrint('[Induction] refreshSession failed: $e');
      debugPrint('$st');
    }
  }

  debugPrint(
    '[Induction] Calling Supabase.instance.client.auth.signInAnonymously()',
  );
  final res = await Supabase.instance.client.auth.signInAnonymously();

  final userId = res.user?.id ?? res.session?.user.id;
  debugPrint('User ID: $userId');
  debugPrint(
    '[Induction] signInAnonymously completed: session=${res.session != null} '
    '(connection live)',
  );

  if (res.session == null || userId == null) {
    throw AuthException(
      'Anonymous sign-in returned no session. In the Supabase project that '
      'matches SUPABASE_URL, open Authentication → Sign In / Providers → '
      'Anonymous, enable it, and save. Use the API anon / publishable key from '
      'Settings → API for this project.',
    );
  }
  return userId;
}

/// Schema (Supabase):
/// • profiles: id, full_name, personal_id, credibility_score
/// • ustad_prompts: id, trigger_event, prompt_english, prompt_urdu
class InductionScreen extends StatefulWidget {
  const InductionScreen({super.key});

  @override
  State<InductionScreen> createState() => _InductionScreenState();
}

class _InductionScreenState extends State<InductionScreen> {
  final _formKey = GlobalKey<FormState>();
  final _nameController = TextEditingController();

  bool _busy = false;
  String? _generatedPersonalId;

  static const _borderSide = BorderSide(color: Colors.black, width: 1);
  static const String _onInductionTrigger = 'on_induction';
  static final RegExp _nameInputAllowed = RegExp(
    r"[\p{L}\s\-.']",
    unicode: true,
  );

  @override
  void initState() {
    super.initState();
    _nameController.addListener(_onNameChanged);
  }

  void _onNameChanged() {
    if (!mounted) return;
    final id = generatePersonalId(_nameController.text);
    if (id != _generatedPersonalId) {
      setState(() => _generatedPersonalId = id);
    }
  }

  @override
  void dispose() {
    _nameController.removeListener(_onNameChanged);
    _nameController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) {
      debugPrint('[Induction] Submit aborted: form validation failed');
      return;
    }

    final name = _nameController.text.trim();
    final personalId = generatePersonalId(name);
    if (personalId == null || personalId.isEmpty) {
      debugPrint(
        '[Induction] Submit aborted: could not build personal_id from "$name"',
      );
      return;
    }

    setState(() => _busy = true);
    try {
      debugPrint(
        '[Induction] Submit start: full_name="$name" personal_id="$personalId"',
      );
      final client = Supabase.instance.client;

      final userId = await ensureAnonymousSession();
      debugPrint('[Induction] Auth ok, user id: $userId');

      await _upsertProfile(
        client: client,
        userId: userId,
        personalId: personalId,
        fullName: name,
      );

      // Prompt fetch must not undo a successful profile write.
      final prompt = await _fetchOnInductionPrompt(client);

      if (!mounted) return;
      await _showUstadModal(
        context: context,
        english: prompt.$1,
        urdu: prompt.$2,
      );

      if (!mounted) return;
      Navigator.of(context).pushReplacement(
        MaterialPageRoute<void>(
          builder: (_) => const AgaahStationScreen(),
        ),
      );
    } on PostgrestException catch (e, stackTrace) {
      debugPrint(
        '[Induction] PostgrestException: ${e.message}\n'
        '  code: ${e.code}\n'
        '  details: ${e.details}\n'
        '  hint: ${e.hint}',
      );
      debugPrint('[Induction] stackTrace:\n$stackTrace');
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          shape: const RoundedRectangleBorder(borderRadius: BorderRadius.zero),
          content: Text('Could not save profile: ${e.message}'),
        ),
      );
    } on AuthException catch (e, stackTrace) {
      debugPrint(
        '[Induction] AuthException: ${e.message} '
        '(code=${e.code}, statusCode=${e.statusCode})',
      );
      debugPrint('[Induction] stackTrace:\n$stackTrace');
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          shape: const RoundedRectangleBorder(borderRadius: BorderRadius.zero),
          content: Text(e.message),
        ),
      );
    } catch (e, stackTrace) {
      debugPrint('[Induction] Error: $e');
      debugPrint('[Induction] stackTrace:\n$stackTrace');
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          shape: const RoundedRectangleBorder(borderRadius: BorderRadius.zero),
          content: Text('Something went wrong: $e'),
        ),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Columns must match DB: id, full_name, personal_id, credibility_score
  static Future<void> _upsertProfile({
    required SupabaseClient client,
    required String userId,
    required String personalId,
    required String fullName,
  }) async {
    final payload = <String, dynamic>{
      'id': userId,
      'full_name': fullName,
      'personal_id': personalId,
      'credibility_score': 0,
    };
    debugPrint('[Induction] profiles upsert payload: $payload');

    final row = await client
        .from('profiles')
        .upsert(
          payload,
          onConflict: 'id',
        )
        .select('id, full_name, personal_id, credibility_score')
        .maybeSingle();

    debugPrint('[Induction] profiles upsert returned: $row');
  }

  static Future<(String?, String?)> _fetchOnInductionPrompt(
    SupabaseClient client,
  ) async {
    try {
      final row = await client
          .from('ustad_prompts')
          .select('prompt_english, prompt_urdu')
          .eq('trigger_event', _onInductionTrigger)
          .maybeSingle();

      if (row == null) {
        debugPrint(
          '[Induction] ustad_prompts: no row for trigger_event="$_onInductionTrigger"',
        );
        return (null, null);
      }

      final en = _trimmedText(row['prompt_english']);
      final ur = _trimmedText(row['prompt_urdu']);
      debugPrint(
        '[Induction] ustad_prompts loaded: en=${en != null}, ur=${ur != null}',
      );
      return (en, ur);
    } on PostgrestException catch (e, stackTrace) {
      debugPrint(
        '[Induction] ustad_prompts fetch failed (profile may still be saved): '
        '${e.message} code=${e.code} details=${e.details}',
      );
      debugPrint('[Induction] stackTrace:\n$stackTrace');
      return (null, null);
    }
  }

  static String? _trimmedText(Object? value) {
    if (value is String) {
      final t = value.trim();
      if (t.isNotEmpty) return t;
    }
    return null;
  }

  Future<void> _showUstadModal({
    required BuildContext context,
    required String? english,
    required String? urdu,
  }) {
    return showDialog<void>(
      context: context,
      barrierDismissible: true,
      builder: (ctx) {
        return Dialog(
          backgroundColor: Colors.white,
          shape: const RoundedRectangleBorder(
            borderRadius: BorderRadius.zero,
            side: _borderSide,
          ),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'The Ustad',
                    style: Theme.of(ctx).textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                          letterSpacing: 0.5,
                        ),
                  ),
                  const SizedBox(height: 16),
                  if (urdu != null) ...[
                    Align(
                      alignment: Alignment.centerRight,
                      child: Directionality(
                        textDirection: TextDirection.rtl,
                        child: Text(
                          urdu,
                          style: Theme.of(ctx).textTheme.bodyMedium?.copyWith(
                                height: 1.5,
                              ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                  ],
                  if (english != null)
                    Text(
                      english,
                      style: Theme.of(ctx).textTheme.bodyMedium?.copyWith(
                            height: 1.5,
                          ),
                    ),
                  if (english == null && urdu == null)
                    Text(
                      'Welcome. Your profile is ready.',
                      style: Theme.of(ctx).textTheme.bodyMedium,
                    ),
                  const SizedBox(height: 24),
                  Align(
                    alignment: Alignment.centerRight,
                    child: OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: Colors.black,
                        side: _borderSide,
                        shape: const RoundedRectangleBorder(
                          borderRadius: BorderRadius.zero,
                        ),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 20,
                          vertical: 12,
                        ),
                      ),
                      onPressed: () => Navigator.of(ctx).pop(),
                      child: const Text('Continue'),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Scaffold(
      backgroundColor: Colors.white,
      appBar: AppBar(
        title: const Text('Induction'),
        elevation: 0,
        surfaceTintColor: Colors.transparent,
        backgroundColor: Colors.white,
        foregroundColor: Colors.black,
        shape: const Border(
          bottom: BorderSide(color: Colors.black, width: 1),
        ),
      ),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 32),
            child: Form(
              key: _formKey,
              child: Container(
                constraints: const BoxConstraints(maxWidth: 440),
                decoration: BoxDecoration(
                  border: Border.all(color: Colors.black, width: 1),
                  borderRadius: BorderRadius.zero,
                ),
                padding: const EdgeInsets.all(24),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      'Identify',
                      style: theme.textTheme.titleSmall?.copyWith(
                        letterSpacing: 1.2,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 16),
                    TextFormField(
                      controller: _nameController,
                      textCapitalization: TextCapitalization.words,
                      inputFormatters: [
                        FilteringTextInputFormatter.allow(_nameInputAllowed),
                      ],
                      decoration: const InputDecoration(
                        labelText: 'Full name',
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.zero,
                          borderSide: _borderSide,
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.zero,
                          borderSide: _borderSide,
                        ),
                        focusedBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.zero,
                          borderSide: BorderSide(color: Colors.black, width: 1.5),
                        ),
                        errorBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.zero,
                          borderSide: BorderSide(color: Colors.black, width: 1),
                        ),
                        focusedErrorBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.zero,
                          borderSide: BorderSide(color: Colors.black, width: 1.5),
                        ),
                      ),
                      validator: (value) {
                        final v = value?.trim() ?? '';
                        if (v.isEmpty) return 'Name is required';
                        if (generatePersonalId(v) == null) {
                          return 'Enter at least one letter';
                        }
                        return null;
                      },
                    ),
                    const SizedBox(height: 16),
                    DecoratedBox(
                      decoration: BoxDecoration(
                        border: Border.all(color: Colors.black, width: 1),
                        borderRadius: BorderRadius.zero,
                        color: const Color(0xFFF7F7F7),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 10,
                        ),
                        child: Row(
                          children: [
                            Text(
                              'personal_id',
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: Colors.black54,
                                letterSpacing: 0.4,
                              ),
                            ),
                            const Spacer(),
                            SelectableText(
                              _generatedPersonalId ?? '—',
                              style: theme.textTheme.bodyMedium?.copyWith(
                                fontFamily: 'monospace',
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 24),
                    SizedBox(
                      height: 44,
                      child: OutlinedButton(
                        onPressed: _busy ? null : _submit,
                        style: OutlinedButton.styleFrom(
                          foregroundColor: Colors.black,
                          backgroundColor: Colors.white,
                          disabledForegroundColor: Colors.black38,
                          side: _borderSide,
                          shape: const RoundedRectangleBorder(
                            borderRadius: BorderRadius.zero,
                          ),
                        ),
                        child: _busy
                            ? const SizedBox(
                                width: 20,
                                height: 20,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: Colors.black,
                                ),
                              )
                            : const Text('Continue'),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Produces `OP-<FIRST_NAME>.<LAST_INITIAL>` (uppercase letters from the name).
/// Example: "Ali Khan" → `OP-ALI.K`. Single token: `OP-ALI.A`.
String? generatePersonalId(String rawName) {
  final trimmed = rawName.trim();
  if (trimmed.isEmpty) return null;

  final parts = trimmed
      .split(RegExp(r'\s+'))
      .where((p) => p.isNotEmpty)
      .map(_lettersOnly)
      .where((p) => p.isNotEmpty)
      .toList();

  if (parts.isEmpty) return null;

  final first = parts.first.toUpperCase();
  final lastInitial = parts.length > 1
      ? parts.last[0].toUpperCase()
      : parts.first[0].toUpperCase();

  return 'OP-$first.$lastInitial';
}

String _lettersOnly(String input) {
  final buf = StringBuffer();
  for (final r in input.runes) {
    final c = String.fromCharCode(r);
    if (_unicodeLetterOnly.hasMatch(c)) {
      buf.write(c);
    }
  }
  return buf.toString();
}
