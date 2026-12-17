// Automatic FlutterFlow imports
import '/custom_code/widgets/app_palette.dart';
import '/backend/schema/structs/index.dart';
import '/flutter_flow/ff_builtin_enums.dart';
import '/backend/supabase/supabase.dart';
import '/flutter_flow/flutter_flow_theme.dart';
import '/flutter_flow/flutter_flow_util.dart';
import '/custom_code/widgets/index.dart'; // Imports other custom widgets
import '/custom_code/actions/index.dart'; // Imports custom actions
import '/flutter_flow/custom_functions.dart'; // Imports custom functions
import 'package:flutter/material.dart' hide RepeatMode;
import 'app_tr.dart';
// Begin custom widget code
// DO NOT REMOVE OR MODIFY THE CODE ABOVE!

import 'package:flutter/foundation.dart' show kIsWeb, defaultTargetPlatform;
import 'package:image_picker/image_picker.dart';
import '/auth/supabase_auth/auth_util.dart';

const _hPurple = Color(0xFF935CCC);
Color get _hInk => AppPalette.c(0xFF111B21);
Color get _hSoft => AppPalette.c(0xFF667781);
Color get _hTint => AppPalette.c(0xFFEFEBF2);

InputDecoration _boxField(String hint) => InputDecoration(
      hintText: hint,
      hintStyle: TextStyle(color: _hSoft),
      filled: true,
      fillColor: AppPalette.surface,
      contentPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(20),
        borderSide: BorderSide(color: AppPalette.c(0xFFE0E3E7)),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(20),
        borderSide: const BorderSide(color: _hPurple, width: 1.5),
      ),
    );

Widget _sendButton(String label, VoidCallback? onTap, bool busy) => SizedBox(
      width: double.infinity,
      height: 54,
      child: ElevatedButton(
        onPressed: busy ? null : onTap,
        style: ElevatedButton.styleFrom(
          backgroundColor: _hPurple,
          disabledBackgroundColor: _hPurple.withOpacity(0.5),
          foregroundColor: Colors.white,
          elevation: 0,
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(27)),
        ),
        child: busy
            ? const SizedBox(
                width: 22,
                height: 22,
                child: CircularProgressIndicator(
                    strokeWidth: 2.5, color: Colors.white))
            : Text(label,
                style:
                    const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
      ),
    );

Map<String, dynamic> _appInfo() => {
      'platform': kIsWeb ? 'web' : defaultTargetPlatform.name,
      'sent_at': DateTime.now().toIso8601String(),
    };

Future<void> _submit({
  required BuildContext context,
  required String kind,
  required String category,
  required String subject,
  required String message,
  String? screenshotUrl,
}) async {
  await SupaFlow.client.from('support_requests').insert({
    'user_id': currentUserUid,
    'kind': kind,
    'category': category,
    'subject': subject,
    'message': message,
    'screenshot_url': screenshotUrl,
    'app_info': _appInfo(),
  });
}

// ------------------------------------------------------------------- FAQs

class FaqsPage extends StatefulWidget {
  const FaqsPage({super.key, this.width, this.height, this.wallet = false});
  final double? width;
  final double? height;

  /// From the wallet: questions about SchatzWallet only.
  final bool wallet;

  @override
  State<FaqsPage> createState() => _FaqsPageState();
}

class _FaqsPageState extends State<FaqsPage> {
  String _q = '';

  // SchatzWallet questions (wallet Help & Support).
  static const _walletFaqs = <List<String>>[
    [
      'What is SchatzWallet?',
      'SchatzWallet is the wallet inside SchatzApp. Its balance is in Schatz (SFZ). You can send and receive money, top up, buy gift cards, airtime and data, and pay businesses that use SchatzPay.'
    ],
    [
      'How do I create my wallet?',
      'Open the Wallets tab and tap Get Started. Confirm your email with the 6-digit code we send you, then your phone number, and set your wallet PIN.'
    ],
    [
      'Why do I need to verify my identity?',
      'Identity verification (KYC) keeps every wallet safe and is required before you can send or receive money. You can see your status in Wallet > Profile > KYC Status. Your documents are only used for verification.'
    ],
    [
      'How do I top up my wallet?',
      'Tap Top Up on your wallet. When a payment needs to be confirmed, the top-up shows as pending in your history and your wallet is credited as soon as it is confirmed.'
    ],
    [
      'How do I send money?',
      'Tap Send and enter the person\'s SchatzApp username or SFZ account number, then the amount, and confirm with your wallet PIN.'
    ],
    [
      'How do I receive money?',
      'Tap Receive to see your SFZ account number and share it, or your username, with the sender. Money sent to you shows in your balance and history right away.'
    ],
    [
      'How do I pay a business with SchatzPay?',
      'When you pay on a website that uses SchatzPay, you approve the payment in SchatzApp with your wallet PIN. The receipt shows the business and a reference that matches the business\'s own records.'
    ],
    [
      'Where can I find a receipt?',
      'Open the transaction in your wallet history to see the full details and reference. Tap Download to save it or Send Receipt to share it.'
    ],
    [
      'What are my wallet limits?',
      'Go to Wallet > Profile > Account Limits to see how much you can send and receive. Limits can change once your identity is verified.'
    ],
    [
      'I forgot my wallet PIN. What can I do?',
      'On the wallet PIN screen, tap Forgot PIN? and follow the steps. Never share your PIN with anyone, not even someone who says they are from SchatzApp.'
    ],
    [
      'Can I use gift cards, airtime and data?',
      'Yes. Buy Schatz gift cards and send them to anyone, or buy airtime and data for any supported number, straight from your wallet balance.'
    ],
    [
      'I have a business. Can I have a business wallet?',
      'Yes. With a SchatzPay merchant account, tap the switch icon on your wallet profile to move between your personal wallet and your verified businesses.'
    ],
    [
      'Something went wrong with a payment. What should I do?',
      'Go to Wallet > Help & Support and tap Chat with support. Our assistant answers first, and a support agent joins when needed. Keep the transaction reference ready.'
    ],
  ];

  List<List<String>> get _all => widget.wallet ? _walletFaqs : _faqs;

  static const _faqs = <List<String>>[
    [
      'How do I lock a chat?',
      'Turn on Settings > Lock Chat Privacy and set an app password. Then open a chat, tap ⋮ and turn on Lock chat. Locked chats are hidden from your chat list. To find them, type "private" or your locked chat\'s name in the search bar and enter your app password.'
    ],
    [
      'I forgot my app password. What can I do?',
      'Go to Settings > Security > App Password and tap Reset Password. Your locked chats and their history are removed for you only, and you can then create a new password.'
    ],
    [
      'How do I use SchatzApp on my computer?',
      'Open web.schatzapp.com on your computer. On your phone go to Settings > Link a Device and point the camera at the QR code. You can link up to 7 computers and log them out any time from the same page.'
    ],
    [
      'Who can see my stories?',
      'Your contacts can see your stories. You can choose how long a story stays up, turn comments on or off, and see who viewed it and how they reacted.'
    ],
    [
      'How do reactions work on stories?',
      'Tap ❤️ ✌️ 😂 😢 or 😠 on a story. You can pick up to 2 reactions per story. You have 3 seconds to change your mind, after that a reaction stays.'
    ],
    [
      'What are disappearing messages?',
      'In a chat, tap ⋮ then Disappearing messages and choose 24 hours, 7 days or 90 days. New messages in that chat disappear for everyone after that time.'
    ],
    [
      'How do I top up my wallet?',
      'Open the Wallet tab and tap Top Up. When a payment needs to be confirmed, your wallet is credited as soon as the payment is confirmed and the top-up shows as pending in your history until then.'
    ],
    [
      'Why do I need to verify my identity for the wallet?',
      'Identity verification keeps every SchatzApp wallet safe and is required before you can send or receive money. Your documents are only used for verification.'
    ],
    [
      'How do I turn on two-step verification?',
      'Go to Settings > Security > Two-Factor Authentication and create a 6-digit PIN. SchatzApp will ask for it whenever your number signs in on a phone.'
    ],
    [
      'My phone was lost or stolen. What should I do?',
      'If you set trusted contacts in Settings > Security > Close an account for someone, a trusted contact can help you lock your account from another phone using a code sent to them.'
    ],
    [
      'Can I use SchatzApp without internet?',
      'Yes. Your chats, stories and wallet you already opened still show without internet. New messages are sent and received as soon as you are back online.'
    ],
  ];

  @override
  Widget build(BuildContext context) {
    final q = _q.trim().toLowerCase();
    final list = q.isEmpty
        ? _all
        : _all
            .where((f) =>
                f[0].toLowerCase().contains(q) ||
                f[1].toLowerCase().contains(q))
            .toList();
    return SchatzSimplePage(
      title: widget.wallet ? 'SchatzWallet FAQs' : 'FAQs',
      child: ListView(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
        children: [
          TextField(
  textCapitalization: TextCapitalization.sentences,
            onChanged: (v) => setState(() => _q = v),
            decoration: _boxField('Search questions').copyWith(
              prefixIcon: Icon(Icons.search, color: _hSoft),
            ),
          ),
          const SizedBox(height: 16),
          if (list.isEmpty)
            Padding(
              padding: EdgeInsets.only(top: 40),
              child: Text(
                  tr('No answers found. Try other words or contact support.'),
                  textAlign: TextAlign.center,
                  style: TextStyle(color: _hSoft)),
            ),
          for (final f in list)
            Container(
              margin: const EdgeInsets.only(bottom: 10),
              decoration: BoxDecoration(
                color: AppPalette.surface,
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: AppPalette.c(0xFFEFEFF2)),
              ),
              child: Theme(
                data: Theme.of(context)
                    .copyWith(dividerColor: Colors.transparent),
                child: ExpansionTile(
                  tilePadding: const EdgeInsets.symmetric(horizontal: 16),
                  childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                  iconColor: _hPurple,
                  collapsedIconColor: _hSoft,
                  title: Text(f[0],
                      style: TextStyle(
                          color: _hInk,
                          fontSize: 15,
                          fontWeight: FontWeight.w600)),
                  children: [
                    Align(
                      alignment: Alignment.centerLeft,
                      child: Text(f[1],
                          style: TextStyle(
                              color: _hSoft, fontSize: 14, height: 1.5)),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

// -------------------------------------------------------- Contact Support

class ContactSupportPage extends StatelessWidget {
  const ContactSupportPage({super.key, this.width, this.height, this.wallet = false});
  final double? width;
  final double? height;

  /// Opened from the wallet's Help & Support.
  final bool wallet;

  /// Contact Support is a live chat: the assistant answers first and a
  /// person from the SchatzApp team takes over when needed.
  @override
  Widget build(BuildContext context) => AppSupportChatPage(wallet: wallet);
}

// ------------------------------------------------------- Report a Problem

class ReportProblemPage extends StatefulWidget {
  const ReportProblemPage({super.key, this.width, this.height, this.wallet = false});
  final double? width;
  final double? height;

  /// From the wallet: wallet problems only.
  final bool wallet;

  @override
  State<ReportProblemPage> createState() => _ReportProblemPageState();
}

class _ReportProblemPageState extends State<ReportProblemPage> {
  static const _appAreas = [
    'Chats',
    'Calls',
    'Stories',
    'Wallet',
    'Linked devices',
    'Notifications',
    'Something else',
  ];
  static const _walletAreas = [
    'Top up',
    'Sending money',
    'Receiving money',
    'SchatzPay payments',
    'Gift cards',
    'Airtime & data',
    'Wallet PIN',
    'Something else in the wallet',
  ];
  List<String> get _areas => widget.wallet ? _walletAreas : _appAreas;
  late String _area = _areas.first;
  final _message = TextEditingController();
  Uint8List? _shot;
  bool _busy = false;

  Future<void> _pickShot() async {
    try {
      final x = await ImagePicker()
          .pickImage(source: ImageSource.gallery, imageQuality: 70);
      if (x == null) return;
      final b = await x.readAsBytes();
      if (mounted) setState(() => _shot = b);
    } catch (_) {}
  }

  Future<void> _send() async {
    if (_message.text.trim().length < 10) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(tr('Describe what went wrong (at least 10 characters)'))));
      return;
    }
    setState(() => _busy = true);
    try {
      String? url;
      if (_shot != null) {
        final path =
            'support/${currentUserUid}_${DateTime.now().millisecondsSinceEpoch}.jpg';
        await SupaFlow.client.storage.from('chat-media').uploadBinary(
            path, _shot!,
            fileOptions:
                const FileOptions(upsert: true, contentType: 'image/jpeg'));
        url = SupaFlow.client.storage.from('chat-media').getPublicUrl(path);
      }
      await _submit(
        context: context,
        kind: 'problem',
        category: _area,
        subject: widget.wallet ? 'Wallet problem: $_area' : 'Problem: $_area',
        message: _message.text.trim(),
        screenshotUrl: url,
      );
      if (!mounted) return;
      Navigator.of(context).pop();
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(tr('Thanks! Your report was sent to the SchatzApp team.'))));
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(serverErrorText(e))));
    }
  }

  @override
  Widget build(BuildContext context) {
    return SchatzSimplePage(
      title: widget.wallet ? 'Report a wallet problem' : 'Report a Problem',
      child: ListView(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
        children: [
          Text(tr(widget.wallet ? 'What part of the wallet?' : 'Where is the problem?'),
              style: TextStyle(
                  color: _hInk, fontSize: 15, fontWeight: FontWeight.w600)),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final a in _areas)
                ChoiceChip(
                  label: Text(a),
                  selected: _area == a,
                  onSelected: (_) => setState(() => _area = a),
                  selectedColor: _hTint,
                  backgroundColor: AppPalette.surface,
                  side: BorderSide(
                      color: _area == a ? _hPurple : AppPalette.c(0xFFE0E3E7)),
                  labelStyle: TextStyle(
                      color: _area == a ? _hPurple : _hInk,
                      fontWeight: FontWeight.w600),
                  showCheckmark: false,
                ),
            ],
          ),
          const SizedBox(height: 20),
          TextField(
  textCapitalization: TextCapitalization.sentences,
            controller: _message,
            minLines: 6,
            maxLines: 10,
            maxLength: 2000,
            decoration: _boxField(
                'What happened? What did you expect to happen?'),
          ),
          const SizedBox(height: 8),
          InkWell(
            borderRadius: BorderRadius.circular(18),
            onTap: _pickShot,
            child: Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: _hTint,
                borderRadius: BorderRadius.circular(18),
              ),
              child: Row(
                children: [
                  if (_shot != null)
                    ClipRRect(
                      borderRadius: BorderRadius.circular(10),
                      child: Image.memory(_shot!,
                          width: 48, height: 48, fit: BoxFit.cover),
                    )
                  else
                    const Icon(Icons.add_photo_alternate_outlined,
                        color: _hPurple, size: 28),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      _shot != null
                          ? 'Screenshot added (tap to change)'
                          : 'Add a screenshot (optional)',
                      style: TextStyle(
                          color: _hInk, fontWeight: FontWeight.w500),
                    ),
                  ),
                  if (_shot != null)
                    IconButton(
                      icon: Icon(Icons.close, color: _hSoft),
                      onPressed: () => setState(() => _shot = null),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 8),
          Text(
              tr('Your app version and phone type are included to help us fix it.'),
              style: TextStyle(color: _hSoft, fontSize: 12.5)),
          const SizedBox(height: 20),
          _sendButton('Send report', _send, _busy),
        ],
      ),
    );
  }
}

// ---------------------------------------------------- Terms & Conditions

class TermsPage extends StatelessWidget {
  const TermsPage({super.key, this.width, this.height});
  final double? width;
  final double? height;

  static const _sections = <List<String>>[
    [
      '1. About these terms',
      'These terms apply when you use SchatzApp, the messaging and wallet app provided by SchatzApp Limited (RC 9812599), Nigeria. By creating an account or using the app you agree to them.'
    ],
    [
      '2. Your account',
      'You sign up with your own phone number and must keep your device, app password and two-step PIN safe. You are responsible for activity on your account. You must give true information, including for wallet identity verification.'
    ],
    [
      '3. Acceptable use',
      'Do not use SchatzApp to break the law, send spam, scam or harass people, share content you have no right to share, or try to access other accounts or our systems. We may restrict, suspend or close accounts that break these rules.'
    ],
    [
      '4. Messages, calls and stories',
      'You own what you send. You give us permission to store and deliver it so the service works. Stories are visible to your contacts for the time you choose. Disappearing messages are removed after the period set in a chat.'
    ],
    [
      '5. Wallet',
      'Wallet features need identity verification. Top-ups are credited once the payment is confirmed. Airtime, data and gift card purchases are final once delivered. Fees and limits are shown in the app before you confirm.'
    ],
    [
      '6. Privacy',
      'We handle your data as described in our Privacy Policy. We use your contacts only to help you find people you know on SchatzApp.'
    ],
    [
      '7. Changes and contact',
      'We may update these terms and will tell you in the app when we do. Questions? Use Help & Support > Contact Support.'
    ],
  ];

  @override
  Widget build(BuildContext context) {
    return SchatzSimplePage(
      title: 'Terms & Conditions',
      child: ListView(
        padding: const EdgeInsets.fromLTRB(22, 8, 22, 32),
        children: [
          Text('Last updated: 30 November 2026',
              style: TextStyle(color: _hSoft, fontSize: 13)),
          const SizedBox(height: 16),
          for (final s in _sections) ...[
            Text(s[0],
                style: TextStyle(
                    color: _hInk, fontSize: 16, fontWeight: FontWeight.w700)),
            const SizedBox(height: 6),
            Text(s[1],
                style: TextStyle(
                    color: _hSoft, fontSize: 14.5, height: 1.55)),
            const SizedBox(height: 18),
          ],
        ],
      ),
    );
  }
}
// Set your widget name, define your parameter, and then add the
// boilerplate code using the `</>` button on the right!
