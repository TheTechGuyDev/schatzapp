import '/flutter_flow/ff_builtin_enums.dart';
import '/flutter_flow/flutter_flow_theme.dart';
import '/flutter_flow/flutter_flow_util.dart';
import '/custom_code/widgets/index.dart' as custom_widgets;
import '/custom_code/actions/index.dart' as actions;
import '/flutter_flow/custom_functions.dart' as functions;
import 'package:flutter/services.dart';
import 'package:pin_code_fields/pin_code_fields.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:google_fonts/google_fonts.dart';
import 'email_verify_component_model.dart';
export 'email_verify_component_model.dart';

class EmailVerifyComponentWidget extends StatefulWidget {
  const EmailVerifyComponentWidget({
    super.key,
    this.onEmailVerified,
    this.signupPhone,
    this.signupEmail,
  });

  final Future Function()? onEmailVerified;
  final String? signupPhone;
  final String? signupEmail;

  @override
  State<EmailVerifyComponentWidget> createState() =>
      _EmailVerifyComponentWidgetState();
}

class _EmailVerifyComponentWidgetState
    extends State<EmailVerifyComponentWidget> {
  late EmailVerifyComponentModel _model;

  @override
  void setState(VoidCallback callback) {
    super.setState(callback);
    _model.onUpdate();
  }

  bool _resending = false;
  bool _counting = false;

  String get _cdKey => actions.ResendCooldown.keyFor(
      'email', (widget.signupEmail ?? '').trim());

  Future<void> _runCountdown() async {
    if (_counting) return;
    _counting = true;
    while (mounted && _model.secondsLeft > 0) {
      await Future.delayed(const Duration(seconds: 1));
      _model.secondsLeft = actions.ResendCooldown.secondsLeft(_cdKey);
      safeSetState(() {});
    }
    _counting = false;
  }

  /// Sends a new email code and tells the user whether it worked.
  Future<void> _resendEmailCode() async {
    void say(String t) => ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(t)));
    if (_resending) return;
    if (_model.secondsLeft > 0) {
      say(actions.ResendCooldown.waitMessage(_model.secondsLeft));
      return;
    }
    final email = (widget.signupEmail ?? '').trim();
    if (email.isEmpty) {
      say('No email address to send the code to.');
      return;
    }
    _resending = true;
    safeSetState(() {});
    final ok = await actions.sendWalletOtp('email', email);
    _resending = false;
    if (!mounted) return;
    if (!ok) {
      say(actions.walletOtpError.isNotEmpty
          ? actions.walletOtpError
          : 'Could not send the code. Check your connection and try again.');
      safeSetState(() {});
      return;
    }
    say('A new code was sent to $email');
    _model.secondsLeft = actions.ResendCooldown.secondsLeft(_cdKey);
    safeSetState(() {});
    _runCountdown();
  }

  @override
  void initState() {
    super.initState();
    _model = createModel(context, () => EmailVerifyComponentModel());

    // Resend wait: 45 s, then 2 min, then 25 min (saved on the device).
    _model.secondsLeft = actions.ResendCooldown.secondsLeft(_cdKey);
    SchedulerBinding.instance.addPostFrameCallback((_) async {
      await actions.ResendCooldown.init();
      _model.secondsLeft = actions.ResendCooldown.secondsLeft(_cdKey);
      safeSetState(() {});
      _runCountdown();
    });

    _model.verifyPinCodeFocusNode ??= FocusNode();

    WidgetsBinding.instance.addPostFrameCallback((_) => safeSetState(() {}));
  }

  @override
  void dispose() {
    _model.maybeDispose();

    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.max,
      children: [
        Padding(
          padding: EdgeInsetsDirectional.fromSTEB(0.0, 20.0, 0.0, 20.0),
          child: custom_widgets.PinTapFix(focusNode: _model.verifyPinCodeFocusNode, child: PinCodeTextField(
            autoDisposeControllers: false,
            appContext: context,
            length: 6,
            textStyle: FlutterFlowTheme.of(context).bodyLarge.override(
                  font: GoogleFonts.plusJakartaSans(
                    fontWeight:
                        FlutterFlowTheme.of(context).bodyLarge.fontWeight,
                    fontStyle: FlutterFlowTheme.of(context).bodyLarge.fontStyle,
                  ),
                  letterSpacing: 0.0,
                  fontWeight: FlutterFlowTheme.of(context).bodyLarge.fontWeight,
                  fontStyle: FlutterFlowTheme.of(context).bodyLarge.fontStyle,
                ),
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            enableActiveFill: false,
            autoFocus: true,
            focusNode: _model.verifyPinCodeFocusNode,
            enablePinAutofill: false,
            errorTextSpace: 16.0,
            showCursor: true,
            cursorColor: FlutterFlowTheme.of(context).primary,
            obscureText: false,
            keyboardType: TextInputType.number,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            pinTheme: PinTheme(
              fieldHeight: 50.0,
              fieldWidth: 44.0,
              borderWidth: 2.0,
              borderRadius: BorderRadius.only(
                bottomLeft: Radius.circular(12.0),
                bottomRight: Radius.circular(12.0),
                topLeft: Radius.circular(12.0),
                topRight: Radius.circular(12.0),
              ),
              shape: PinCodeFieldShape.box,
              activeColor: FlutterFlowTheme.of(context).primaryText,
              inactiveColor: FlutterFlowTheme.of(context).alternate,
              selectedColor: FlutterFlowTheme.of(context).primary,
            ),
            controller: _model.verifyPinCode,
            onChanged: (_) {},
            autovalidateMode: AutovalidateMode.onUserInteraction,
            validator: _model.verifyPinCodeValidator.asValidator(context),
          )),
        ),
        Row(
          mainAxisSize: MainAxisSize.max,
          mainAxisAlignment: (FFMainAxisAlignment.center).flutterValue,
          children: [
            Padding(
              padding: EdgeInsetsDirectional.fromSTEB(0.0, 0.0, 0.0, 10.0),
              // Tap "You can resend the code now" to send a new code.
              child: InkWell(
                onTap: _model.secondsLeft > 0 || _resending
                    ? null
                    : () async => _resendEmailCode(),
                child: Text(
                valueOrDefault<String>(
                  _resending
                      ? 'Sending a new code…'
                      : _model.secondsLeft > 0
                      ? 'Resend code in ${functions.formatCountdown(_model.secondsLeft)}'
                      : 'You can resend the code now',
                  'Resend code in 00:45',
                ),
                style: FlutterFlowTheme.of(context).bodyMedium.override(
                      font: GoogleFonts.plusJakartaSans(
                        fontWeight: FontWeight.bold,
                        fontStyle:
                            FlutterFlowTheme.of(context).bodyMedium.fontStyle,
                      ),
                      color: Color(0xFF935CCC),
                      letterSpacing: 0.0,
                      fontWeight: FontWeight.bold,
                      fontStyle:
                          FlutterFlowTheme.of(context).bodyMedium.fontStyle,
                      decoration: _model.secondsLeft > 0
                          ? TextDecoration.none
                          : TextDecoration.underline,
                    ),
              ),
              ),
            ),
          ].divide(SizedBox(width: 15.0)),
        ),
        Padding(
          padding: EdgeInsetsDirectional.fromSTEB(0.0, 0.0, 0.0, 10.0),
          child: InkWell(
            splashColor: Colors.transparent,
            focusColor: Colors.transparent,
            hoverColor: Colors.transparent,
            highlightColor: Colors.transparent,
            onTap: () async {
              _model.emailOtpResult = await actions.checkWalletOtp(
                'email',
                widget.signupEmail!,
                _model.verifyPinCode!.text,
              );
              if (_model.emailOtpResult == true) {
                await actions.sendWalletOtp(
                  'sms',
                  widget.signupPhone!,
                );
                await widget.onEmailVerified?.call();
              } else {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text(
                      'Invalid or expired code. Please try again.',
                      style: TextStyle(
                        color: Colors.white,
                      ),
                    ),
                    duration: Duration(milliseconds: 4000),
                  ),
                );
              }

              safeSetState(() {});
            },
            child: Container(
              width: double.infinity,
              height: 50.0,
              decoration: BoxDecoration(
                color: Color(0xFF935CCC),
                borderRadius: BorderRadius.circular(30.0),
              ),
              child: Align(
                alignment: AlignmentDirectional(0.0, 0.0),
                child: Text(
                  FFLocalizations.of(context).getText(
                    'd3ky7sc7' /* Verify */,
                  ),
                  style: FlutterFlowTheme.of(context).bodyMedium.override(
                        font: GoogleFonts.plusJakartaSans(
                          fontWeight: FontWeight.bold,
                          fontStyle:
                              FlutterFlowTheme.of(context).bodyMedium.fontStyle,
                        ),
                        color: FlutterFlowTheme.of(context).secondaryBackground,
                        fontSize: 16.0,
                        letterSpacing: 0.0,
                        fontWeight: FontWeight.bold,
                        fontStyle:
                            FlutterFlowTheme.of(context).bodyMedium.fontStyle,
                      ),
                ),
              ),
            ),
          ),
        ),
        Padding(
          padding: EdgeInsetsDirectional.fromSTEB(0.0, 40.0, 0.0, 0.0),
          child: Row(
            mainAxisSize: MainAxisSize.max,
            mainAxisAlignment: (FFMainAxisAlignment.center).flutterValue,
            children: [
              Text(
                FFLocalizations.of(context).getText(
                  '138ojfrf' /* Didn't receive the code? */,
                ),
                style: FlutterFlowTheme.of(context).bodyMedium.override(
                      font: GoogleFonts.plusJakartaSans(
                        fontWeight: FontWeight.w600,
                        fontStyle:
                            FlutterFlowTheme.of(context).bodyMedium.fontStyle,
                      ),
                      color: FlutterFlowTheme.of(context).secondaryText,
                      fontSize: 12.0,
                      letterSpacing: 0.0,
                      fontWeight: FontWeight.w600,
                      fontStyle:
                          FlutterFlowTheme.of(context).bodyMedium.fontStyle,
                    ),
              ),
              InkWell(
                splashColor: Colors.transparent,
                focusColor: Colors.transparent,
                hoverColor: Colors.transparent,
                highlightColor: Colors.transparent,
                onTap: () async {
                  await _resendEmailCode();
                },
                child: Row(
                  mainAxisSize: MainAxisSize.max,
                  children: [
                    Padding(
                      padding: EdgeInsets.all(10.0),
                      child: InkWell(
                        splashColor: Colors.transparent,
                        focusColor: Colors.transparent,
                        hoverColor: Colors.transparent,
                        highlightColor: Colors.transparent,
                        onTap: () async {
                          await _resendEmailCode();
                        },
                        child: Text(
                          FFLocalizations.of(context).getText(
                            'cm7thjl1' /* Check spam or resend */,
                          ),
                          style:
                              FlutterFlowTheme.of(context).bodyMedium.override(
                                    font: GoogleFonts.plusJakartaSans(
                                      fontWeight: FontWeight.w600,
                                      fontStyle: FlutterFlowTheme.of(context)
                                          .bodyMedium
                                          .fontStyle,
                                    ),
                                    color: Color(0xFF935CCC),
                                    fontSize: 12.0,
                                    letterSpacing: 0.0,
                                    fontWeight: FontWeight.w600,
                                    fontStyle: FlutterFlowTheme.of(context)
                                        .bodyMedium
                                        .fontStyle,
                                  ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ].divide(SizedBox(width: 10.0)),
          ),
        ),
      ].divide(SizedBox(height: 10.0)),
    );
  }
}
