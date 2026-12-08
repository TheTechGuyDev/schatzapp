import '/flutter_flow/ff_builtin_enums.dart';
import '/flutter_flow/flutter_flow_theme.dart';
import '/flutter_flow/flutter_flow_util.dart';
import '/flutter_flow/custom_functions.dart' as functions;
import 'package:flutter/material.dart';
import 'package:flutter_staggered_grid_view/flutter_staggered_grid_view.dart';
import 'package:google_fonts/google_fonts.dart';
import 'data_plan_selection_model.dart';
export 'data_plan_selection_model.dart';

class DataPlanSelectionWidget extends StatefulWidget {
  const DataPlanSelectionWidget({
    super.key,
    this.operatorCurrency,
    this.onPlanSelected,
    this.planLabels,
    this.planAmounts,
    this.fxRateToEur,
  });

  final String? operatorCurrency;
  final Future Function(double selectedAmount, String selectedLabel)?
      onPlanSelected;
  final List<String>? planLabels;
  final List<double>? planAmounts;
  final double? fxRateToEur;

  @override
  State<DataPlanSelectionWidget> createState() =>
      _DataPlanSelectionWidgetState();
}

class _DataPlanSelectionWidgetState extends State<DataPlanSelectionWidget> {
  late DataPlanSelectionModel _model;

  /// 0 Best Offer (all), 1 Daily, 2 Weekly, 3 Monthly.
  int _tab = 0;

  /// Puts a plan in Daily (up to 3 days), Weekly (4 to 14 days) or
  /// Monthly (15 days and more) from its validity text.
  static int _category(String? validity) {
    final v = (validity ?? '').toLowerCase();
    if (v.trim().isEmpty) return 0;
    final n = int.tryParse(RegExp(r'(\d+)').firstMatch(v)?.group(1) ?? '');
    int days;
    if (v.contains('year')) {
      days = 365 * (n ?? 1);
    } else if (v.contains('month')) {
      days = 30 * (n ?? 1);
    } else if (v.contains('week')) {
      days = 7 * (n ?? 1);
    } else if (v.contains('daily') || v.contains('day') || v.contains('hour') ||
        v.contains('night')) {
      days = v.contains('hour') || v.contains('night') ? 1 : (n ?? 1);
    } else if (n != null) {
      days = n;
    } else {
      return 0;
    }
    if (days <= 3) return 1;
    if (days <= 14) return 2;
    return 3;
  }

  @override
  void setState(VoidCallback callback) {
    super.setState(callback);
    _model.onUpdate();
  }

  @override
  void initState() {
    super.initState();
    _model = createModel(context, () => DataPlanSelectionModel());

    WidgetsBinding.instance.addPostFrameCallback((_) => safeSetState(() {}));
  }

  @override
  void dispose() {
    _model.maybeDispose();

    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      height: 660.0,
      decoration: BoxDecoration(
        color: FlutterFlowTheme.of(context).secondaryBackground,
        borderRadius: BorderRadius.only(
          topLeft: Radius.circular(30.0),
          topRight: Radius.circular(30.0),
        ),
      ),
      child: Padding(
        padding: EdgeInsetsDirectional.fromSTEB(20.0, 20.0, 20.0, 10.0),
        child: Column(
          mainAxisSize: MainAxisSize.max,
          children: [
            Padding(
              padding: EdgeInsetsDirectional.fromSTEB(0.0, 0.0, 0.0, 10.0),
              child: Text(
                FFLocalizations.of(context).getText(
                  'jdcqoyca' /* Data Plans */,
                ),
                style: FlutterFlowTheme.of(context).bodyMedium.override(
                      font: GoogleFonts.plusJakartaSans(
                        fontWeight: FontWeight.bold,
                        fontStyle:
                            FlutterFlowTheme.of(context).bodyMedium.fontStyle,
                      ),
                      fontSize: 16.0,
                      letterSpacing: 0.0,
                      fontWeight: FontWeight.bold,
                      fontStyle:
                          FlutterFlowTheme.of(context).bodyMedium.fontStyle,
                    ),
              ),
            ),
            Padding(
              padding: EdgeInsetsDirectional.fromSTEB(0.0, 14.0, 0.0, 18.0),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  for (var t = 0; t < 4; t++)
                    InkWell(
                      onTap: () => safeSetState(() => _tab = t),
                      borderRadius: BorderRadius.circular(16),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 6, vertical: 6),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              FFLocalizations.of(context).getText(const [
                                'pyhho7ra' /* Best Offer */,
                                'qsjuftcp' /* Daily */,
                                'b4gwxjyp' /* Weekly */,
                                'qinloll5' /* Monthly */,
                              ][t]),
                              style: GoogleFonts.plusJakartaSans(
                                fontSize: 13.5,
                                fontWeight: _tab == t
                                    ? FontWeight.w700
                                    : FontWeight.w500,
                                color: _tab == t
                                    ? const Color(0xFF935CCC)
                                    : FlutterFlowTheme.of(context).primaryText,
                              ),
                            ),
                            const SizedBox(height: 5),
                            AnimatedContainer(
                              duration: const Duration(milliseconds: 180),
                              height: 3,
                              width: _tab == t ? 26 : 0,
                              decoration: BoxDecoration(
                                color: const Color(0xFF935CCC),
                                borderRadius: BorderRadius.circular(2),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ),
            Expanded(
              child: Builder(
                builder: (context) {
                  final all = widget.planLabels?.toList() ?? [];
                  // Positions in the full list, so the right price is used.
                  final idx = <int>[
                    for (var i = 0; i < all.length; i++)
                      if (_tab == 0 ||
                          _category(functions.parseDataPlanField(
                                  all[i], 'validity')) ==
                              _tab)
                        i
                  ];
                  final data = [for (final i in idx) all[i]];
                  if (data.isEmpty) {
                    return Center(
                      child: Text(
                        'No plans in this group',
                        style: GoogleFonts.plusJakartaSans(
                            color: FlutterFlowTheme.of(context).secondaryText),
                      ),
                    );
                  }

                  return MasonryGridView.builder(
                    gridDelegate:
                        SliverSimpleGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: 3,
                    ),
                    crossAxisSpacing: 10.0,
                    mainAxisSpacing: 15.0,
                    itemCount: data.length,
                    itemBuilder: (context, dataIndex) {
                      final dataItem = data[dataIndex];
                      return InkWell(
                        splashColor: Colors.transparent,
                        focusColor: Colors.transparent,
                        hoverColor: Colors.transparent,
                        highlightColor: Colors.transparent,
                        onTap: () async {
                          await widget.onPlanSelected?.call(
                            (widget.planAmounts!
                                .elementAtOrNull(idx[dataIndex]))!,
                            (widget.planLabels!
                                .elementAtOrNull(idx[dataIndex]))!,
                          );
                          Navigator.pop(context);
                        },
                        child: Container(
                          width: 100.0,
                          height: 150.0,
                          decoration: BoxDecoration(
                            color: FlutterFlowTheme.of(context).alternate,
                            borderRadius: BorderRadius.circular(15.0),
                            border: Border.all(
                              color: Color(0x2F935CCC),
                            ),
                          ),
                          child: Column(
                            mainAxisSize: MainAxisSize.max,
                            mainAxisAlignment:
                                (FFMainAxisAlignment.spaceBetween).flutterValue,
                            children: [
                              Padding(
                                padding: EdgeInsetsDirectional.fromSTEB(
                                    5.0, 10.0, 5.0, 3.0),
                                child: Column(
                                  mainAxisSize: MainAxisSize.max,
                                  crossAxisAlignment:
                                      (FFCrossAxisAlignment.center)
                                          .flutterValue,
                                  textBaseline: TextBaseline.alphabetic,
                                  children: [
                                    Text(
                                      valueOrDefault<String>(
                                        functions.parseDataPlanField(
                                            dataItem, 'size'),
                                        '20GB',
                                      ),
                                      style: FlutterFlowTheme.of(context)
                                          .bodyMedium
                                          .override(
                                            font: GoogleFonts.plusJakartaSans(
                                              fontWeight: FontWeight.w600,
                                              fontStyle:
                                                  FlutterFlowTheme.of(context)
                                                      .bodyMedium
                                                      .fontStyle,
                                            ),
                                            fontSize: 18.0,
                                            letterSpacing: 0.0,
                                            fontWeight: FontWeight.w600,
                                            fontStyle:
                                                FlutterFlowTheme.of(context)
                                                    .bodyMedium
                                                    .fontStyle,
                                          ),
                                    ),
                                    Text(
                                      valueOrDefault<String>(
                                        functions.parseDataPlanField(
                                            dataItem, 'validity'),
                                        '1 Day',
                                      ),
                                      style: FlutterFlowTheme.of(context)
                                          .bodyMedium
                                          .override(
                                            font: GoogleFonts.plusJakartaSans(
                                              fontWeight:
                                                  FlutterFlowTheme.of(context)
                                                      .bodyMedium
                                                      .fontWeight,
                                              fontStyle:
                                                  FlutterFlowTheme.of(context)
                                                      .bodyMedium
                                                      .fontStyle,
                                            ),
                                            letterSpacing: 0.0,
                                            fontWeight:
                                                FlutterFlowTheme.of(context)
                                                    .bodyMedium
                                                    .fontWeight,
                                            fontStyle:
                                                FlutterFlowTheme.of(context)
                                                    .bodyMedium
                                                    .fontStyle,
                                          ),
                                    ),
                                    if (functions.parseDataPlanField(
                                            dataItem, 'extra') !=
                                        ' ')
                                      Padding(
                                        padding: EdgeInsetsDirectional.fromSTEB(
                                            5.0, 0.0, 0.0, 0.0),
                                        child: Text(
                                          valueOrDefault<String>(
                                            functions.parseDataPlanField(
                                                dataItem, 'extra'),
                                            'YouTube night',
                                          ),
                                          style: FlutterFlowTheme.of(context)
                                              .bodyMedium
                                              .override(
                                                font:
                                                    GoogleFonts.plusJakartaSans(
                                                  fontWeight: FontWeight.w600,
                                                  fontStyle:
                                                      FlutterFlowTheme.of(
                                                              context)
                                                          .bodyMedium
                                                          .fontStyle,
                                                ),
                                                fontSize: 10.0,
                                                letterSpacing: 0.0,
                                                fontWeight: FontWeight.w600,
                                                fontStyle:
                                                    FlutterFlowTheme.of(context)
                                                        .bodyMedium
                                                        .fontStyle,
                                              ),
                                        ),
                                      ),
                                  ].divide(SizedBox(height: 9.0)),
                                ),
                              ),
                              Container(
                                width: double.infinity,
                                height: 30.0,
                                decoration: BoxDecoration(
                                  color: Color(0x2F935CCC),
                                  borderRadius: BorderRadius.only(
                                    bottomLeft: Radius.circular(15.0),
                                    bottomRight: Radius.circular(15.0),
                                  ),
                                ),
                                child: Align(
                                  alignment: AlignmentDirectional(0.0, 0.0),
                                  child: Text(
                                    valueOrDefault<String>(
                                      '${dataItem.split(' - ').first.replaceAll(RegExp(r'[0-9.,]'), '')}${functions.parseDataPlanField(dataItem, 'price')}',
                                      '50,000',
                                    ),
                                    style: FlutterFlowTheme.of(context)
                                        .bodyMedium
                                        .override(
                                          font: GoogleFonts.plusJakartaSans(
                                            fontWeight: FontWeight.w500,
                                            fontStyle:
                                                FlutterFlowTheme.of(context)
                                                    .bodyMedium
                                                    .fontStyle,
                                          ),
                                          color: FlutterFlowTheme.of(context)
                                              .primaryText,
                                          letterSpacing: 0.0,
                                          fontWeight: FontWeight.w500,
                                          fontStyle:
                                              FlutterFlowTheme.of(context)
                                                  .bodyMedium
                                                  .fontStyle,
                                        ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}
