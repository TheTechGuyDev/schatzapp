import '/custom_code/widgets/app_palette.dart';
import '/auth/supabase_auth/auth_util.dart';
import '/flutter_flow/flutter_flow_icon_button.dart';
import '/flutter_flow/flutter_flow_theme.dart';
import '/flutter_flow/flutter_flow_util.dart';
import '/custom_code/widgets/index.dart' as custom_widgets;
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'scheduled_calls_model.dart';
export 'scheduled_calls_model.dart';

class ScheduledCallsWidget extends StatefulWidget {
  const ScheduledCallsWidget({super.key});

  static String routeName = 'ScheduledCalls';
  static String routePath = '/scheduledCalls';

  @override
  State<ScheduledCallsWidget> createState() => _ScheduledCallsWidgetState();
}

class _ScheduledCallsWidgetState extends State<ScheduledCallsWidget> {
  late ScheduledCallsModel _model;

  final scaffoldKey = GlobalKey<ScaffoldState>();

  @override
  void initState() {
    super.initState();
    _model = createModel(context, () => ScheduledCallsModel());

    WidgetsBinding.instance.addPostFrameCallback((_) => safeSetState(() {}));
  }

  @override
  void dispose() {
    _model.dispose();

    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Title(
        title: 'ScheduledCalls',
        color: FlutterFlowTheme.of(context).primary.withAlpha(0XFF),
        child: GestureDetector(
          onTap: () {
            FocusScope.of(context).unfocus();
            FocusManager.instance.primaryFocus?.unfocus();
          },
          child: Scaffold(
            key: scaffoldKey,
            backgroundColor: AppPalette.surface,
            body: SafeArea(
              top: true,
              child: Container(
                width: double.infinity,
                height: double.infinity,
                child: custom_widgets.ScheduledCallsView(
                  width: double.infinity,
                  height: double.infinity,
                  currentUserId: currentUserUid,
                ),
              ),
            ),
          ),
        ));
  }
}
