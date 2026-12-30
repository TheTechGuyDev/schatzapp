import '/custom_code/widgets/app_palette.dart';
import '/auth/supabase_auth/auth_util.dart';
import '/backend/schema/structs/index.dart';
import '/flutter_flow/ff_builtin_enums.dart';
import '/flutter_flow/flutter_flow_animations.dart';
import '/flutter_flow/flutter_flow_theme.dart';
import '/flutter_flow/flutter_flow_util.dart';
import '/custom_code/actions/index.dart' as actions;
import '/custom_code/widgets/index.dart' as custom_widgets;
import '/flutter_flow/custom_functions.dart' as functions;
import '/backend/supabase/supabase.dart';
import 'package:flutter/material.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:provider/provider.dart';
import 'users_story_model.dart';
export 'users_story_model.dart';

class UsersStoryWidget extends StatefulWidget {
  const UsersStoryWidget({
    super.key,
    this.storyGroups,
    this.groupIndex,
    this.currentUserId,
  });

  final List<StoryGroupStruct>? storyGroups;
  final int? groupIndex;
  final String? currentUserId;

  static String routeName = 'users_story';
  static String routePath = '/usersStory';

  @override
  State<UsersStoryWidget> createState() => _UsersStoryWidgetState();
}

class _UsersStoryWidgetState extends State<UsersStoryWidget>
    with TickerProviderStateMixin {
  late UsersStoryModel _model;

  final scaffoldKey = GlobalKey<ScaffoldState>();
  var hasTextTriggered1 = false;
  var hasTextTriggered2 = false;
  var hasIconTriggered = false;
  final animationsMap = <String, AnimationInfo>{};

  /// Reactions I gave the story on screen (same data as For You).
  Set<String> _myReactions = {};
  String? _reactionsFor;
  String? _pop;

  String? get _currentStatusId => FFAppState()
      .friendsStoriesList
      .elementAtOrNull(widget.groupIndex ?? 0)
      ?.items
      .elementAtOrNull(_model.currentStoryItemIndex)
      ?.id;

  bool _menuOpen = false;

  /// Pause the story while writing a comment or while the ⋮ menu is open.
  void _syncHold() {
    custom_widgets.StoryPlayer.hold.value = _replyActive || _menuOpen;
  }

  bool get _replyActive =>
      (_model.textFieldFocusNode?.hasFocus ?? false) ||
      (_model.textController?.text.trim().isNotEmpty ?? false);

  Future<void> _loadMyReactions() async {
    final id = _currentStatusId;
    if (id == null || id.isEmpty) return;
    _reactionsFor = id;
    try {
      final rows = await SupaFlow.client
          .from('status_reactions')
          .select('reaction_type')
          .eq('status_id', id)
          .eq('user_id', currentUserUid);
      if (!mounted || _currentStatusId != id) return;
      setState(() => _myReactions = {
            for (final r in rows)
              (r['reaction_type'] == 'thumbs'
                  ? 'laugh'
                  : '${r['reaction_type']}')
          });
    } catch (_) {}
  }

  /// Pop animation + highlight right away; the real state reloads after
  /// the reply is sent (the For You sync skips it at the 2-reaction limit).
  void _bumpReaction(String type) {
    setState(() {
      _pop = type;
      if (_myReactions.length < 2) _myReactions.add(type);
    });
    Future.delayed(const Duration(milliseconds: 240), () {
      if (mounted) setState(() => _pop = null);
    });
    Future.delayed(const Duration(milliseconds: 1500), () {
      if (mounted) _loadMyReactions();
    });
  }

  void _onOwnerPrefs() => safeSetState(() {});

  @override
  void initState() {
    super.initState();
    _model = createModel(context, () => UsersStoryModel());
    actions.StoryOwnerPrefs.tick.addListener(_onOwnerPrefs);

    _model.textController ??= TextEditingController();
    _model.textFieldFocusNode ??= FocusNode();
    _model.textFieldFocusNode!.addListener(() {
      _syncHold();
      safeSetState(() {});
    });
    _model.textController!.addListener(() {
      _syncHold();
      safeSetState(() {});
    });

    animationsMap.addAll({
      'textOnActionTriggerAnimation1': AnimationInfo(
        trigger: AnimationTrigger.onActionTrigger,
        applyInitialState: false,
        effectsBuilder: () => [
          MoveEffect(
            curve: Curves.easeInOut,
            delay: 0.0.ms,
            duration: 600.0.ms,
            begin: Offset(0.0, -61.0),
            end: Offset(0.0, 0.0),
          ),
        ],
      ),
      'textOnActionTriggerAnimation2': AnimationInfo(
        trigger: AnimationTrigger.onActionTrigger,
        applyInitialState: false,
        effectsBuilder: () => [
          MoveEffect(
            curve: Curves.easeInOut,
            delay: 0.0.ms,
            duration: 600.0.ms,
            begin: Offset(0.0, -61.0),
            end: Offset(0.0, 0.0),
          ),
        ],
      ),
      'iconOnActionTriggerAnimation': AnimationInfo(
        trigger: AnimationTrigger.onActionTrigger,
        applyInitialState: false,
        effectsBuilder: () => [
          MoveEffect(
            curve: Curves.easeInOut,
            delay: 0.0.ms,
            duration: 600.0.ms,
            begin: Offset(0.0, -61.0),
            end: Offset(0.0, 0.0),
          ),
        ],
      ),
    });
    setupAnimations(
      animationsMap.values.where((anim) =>
          anim.trigger == AnimationTrigger.onActionTrigger ||
          !anim.applyInitialState),
      this,
    );

    WidgetsBinding.instance.addPostFrameCallback((_) => safeSetState(() {}));
  }

  @override
  void dispose() {
    actions.StoryOwnerPrefs.tick.removeListener(_onOwnerPrefs);
    custom_widgets.StoryPlayer.hold.value = false;
    _model.dispose();

    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_currentStatusId != null && _currentStatusId != _reactionsFor) {
      _reactionsFor = _currentStatusId;
      _myReactions = {};
      WidgetsBinding.instance.addPostFrameCallback((_) => _loadMyReactions());
    }
    context.watch<FFAppState>();

    return Title(
        title: 'users_story',
        color: FlutterFlowTheme.of(context).primary.withAlpha(0XFF),
        child: GestureDetector(
          onTap: () {
            FocusScope.of(context).unfocus();
            FocusManager.instance.primaryFocus?.unfocus();
          },
          child: Scaffold(
            key: scaffoldKey,
            backgroundColor: FlutterFlowTheme.of(context).primaryBackground,
            body: SafeArea(
              bottom: false,
              child: Column(
              mainAxisSize: MainAxisSize.max,
              children: [
                Expanded(
                  child: Stack(
                    children: [
                      Container(
                        width: double.infinity,
                        height: double.infinity,
                        child: custom_widgets.StoryPlayer(
                          width: double.infinity,
                          height: double.infinity,
                          viewerId: widget.currentUserId!,
                          items: FFAppState()
                              .friendsStoriesList
                              .elementAtOrNull(widget.groupIndex!)!
                              .items,
                          // Start at the first story not seen yet; if all
                          // were seen, start from the beginning.
                          startIndex: () {
                            final items = FFAppState()
                                .friendsStoriesList
                                .elementAtOrNull(widget.groupIndex!)!
                                .items;
                            final i = items.indexWhere((it) =>
                                !actions.viewedStoryIds.contains(it.id));
                            return i < 0 ? 0 : i;
                          }(),
                          isOwnStory: false,
                          onFinishedGroup: () async {
                            if (functions.hasNextGroup(widget.groupIndex!,
                                FFAppState().friendsStoriesList.length)) {
                              if (Navigator.of(context).canPop()) {
                                context.pop();
                              }
                              context.pushNamed(
                                UsersStoryWidget.routeName,
                                queryParameters: {
                                  'groupIndex': serializeParam(
                                    functions
                                        .nextGroupIndex(widget.groupIndex!),
                                    ParamType.int,
                                  ),
                                  'currentUserId': serializeParam(
                                    widget.currentUserId,
                                    ParamType.String,
                                  ),
                                }.withoutNulls,
                              );
                            } else {
                              context.safePop();
                            }
                          },
                          onExitToPrevious: () async {
                            if (widget.groupIndex! > 0) {
                              if (Navigator.of(context).canPop()) {
                                context.pop();
                              }
                              context.pushNamed(
                                UsersStoryWidget.routeName,
                                queryParameters: {
                                  'groupIndex': serializeParam(
                                    functions
                                        .previousGroupIndex(widget.groupIndex!),
                                    ParamType.int,
                                  ),
                                  'currentUserId': serializeParam(
                                    widget.currentUserId,
                                    ParamType.String,
                                  ),
                                }.withoutNulls,
                              );
                            } else {
                              context.safePop();
                            }
                          },
                          onIndexChanged: (index) async {
                            _model.currentStoryItemIndex = index;
                            safeSetState(() {});
                          },
                        ),
                      ),
                      // Press and hold the story: name, time and
                      // reply bar hide until the finger is lifted.
                      ValueListenableBuilder<bool>(
                        valueListenable:
                            custom_widgets.StoryPlayer.chromeHidden,
                        builder: (_, hidden, child) => IgnorePointer(
                          ignoring: hidden,
                          child: AnimatedOpacity(
                            opacity: hidden ? 0 : 1,
                            duration: const Duration(milliseconds: 150),
                            child: child,
                          ),
                        ),
                        child: Stack(
                        children: [
                          Column(
                            mainAxisSize: MainAxisSize.max,
                            mainAxisAlignment:
                                (FFMainAxisAlignment.spaceBetween).flutterValue,
                            children: [
                              Padding(
                                padding: EdgeInsetsDirectional.fromSTEB(
                                    16.0, 25.0, 16.0, 0.0),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  mainAxisAlignment:
                                      MainAxisAlignment.spaceBetween,
                                  children: [
                                    Flexible(
                                      child: Row(
                                        mainAxisSize: MainAxisSize.max,
                                        children: [
                                          Container(
                                            width: 55.0,
                                            height: 55.0,
                                            decoration: BoxDecoration(
                                              color:
                                                  FlutterFlowTheme.of(context)
                                                      .secondaryBackground,
                                              image: DecorationImage(
                                                fit: BoxFit.cover,
                                                image: cachedNetworkImage(
                                                  valueOrDefault<String>(
                                                    '${FFAppState().friendsStoriesList.elementAtOrNull(widget.groupIndex!)?.avatarUrl}',
                                                    'https://plus.unsplash.com/premium_photo-1689551670902-19b441a6afde?q=80&w=387&auto=format&fit=crop&ixlib=rb-4.1.0&ixid=M3wxMjA3fDB8MHxwaG90by1wYWdlfHx8fGVufDB8fHx8fA%3D%3D',
                                                  ),
                                                ).image,
                                              ),
                                              boxShadow: [
                                                BoxShadow(
                                                  blurRadius: 10.0,
                                                  color: Color(0x33000000),
                                                  offset: Offset(
                                                    0.0,
                                                    0.0,
                                                  ),
                                                )
                                              ],
                                              shape: BoxShape.circle,
                                            ),
                                          ),
                                          Flexible(
                                            child: Column(
                                              mainAxisSize: MainAxisSize.max,
                                              crossAxisAlignment:
                                                  CrossAxisAlignment.start,
                                              children: [
                                                Expanded(
                                                  child: Row(children: [Flexible(child: Text(
                                                    valueOrDefault<String>(
                                                      FFAppState()
                                                          .friendsStoriesList
                                                          .elementAtOrNull(
                                                              widget
                                                                  .groupIndex!)
                                                          ?.fullName,
                                                      'Mr Kesta Wealth',
                                                    ),
                                                    maxLines: 1,
                                                    style: FlutterFlowTheme.of(
                                                            context)
                                                        .bodyMedium
                                                        .override(
                                                      font: GoogleFonts
                                                          .plusJakartaSans(
                                                        fontWeight:
                                                            FontWeight.w600,
                                                        fontStyle:
                                                            FlutterFlowTheme.of(
                                                                    context)
                                                                .bodyMedium
                                                                .fontStyle,
                                                      ),
                                                      color: Colors.white,
                                                      fontSize: 16.0,
                                                      letterSpacing: 0.0,
                                                      fontWeight:
                                                          FontWeight.w600,
                                                      fontStyle:
                                                          FlutterFlowTheme.of(
                                                                  context)
                                                              .bodyMedium
                                                              .fontStyle,
                                                      shadows: kOnMediaTextShadows,
                                                    ),
                                                  )), custom_widgets.VerifiedBadge(userId: FFAppState().friendsStoriesList.elementAtOrNull(widget.groupIndex!)?.userId, size: 15)]),
                                                ),
                                                Text(
                                                  dateTimeFormat(
                                                    "relative",
                                                    FFAppState()
                                                        .friendsStoriesList
                                                        .elementAtOrNull(
                                                            widget.groupIndex!)!
                                                        .items
                                                        .elementAtOrNull(_model
                                                            .currentStoryItemIndex)
                                                        ?.createdAt ??
                                                        getCurrentTimestamp,
                                                    locale: FFLocalizations.of(
                                                            context)
                                                        .languageCode,
                                                  ),
                                                  style: FlutterFlowTheme.of(
                                                          context)
                                                      .bodyMedium
                                                      .override(
                                                    font: GoogleFonts
                                                        .plusJakartaSans(
                                                      fontWeight:
                                                          FlutterFlowTheme.of(
                                                                  context)
                                                              .bodyMedium
                                                              .fontWeight,
                                                      fontStyle:
                                                          FlutterFlowTheme.of(
                                                                  context)
                                                              .bodyMedium
                                                              .fontStyle,
                                                    ),
                                                    color: Colors.white,
                                                    fontSize: 12.0,
                                                    letterSpacing: 0.0,
                                                    fontWeight:
                                                        FlutterFlowTheme.of(
                                                                context)
                                                            .bodyMedium
                                                            .fontWeight,
                                                    fontStyle:
                                                        FlutterFlowTheme.of(
                                                                context)
                                                            .bodyMedium
                                                            .fontStyle,
                                                    shadows: kOnMediaTextShadows,
                                                  ),
                                                ),
                                                // Place (Story Settings > Show Location).
                                                FutureBuilder<String>(
                                                  future: actions.storyLocation(
                                                      FFAppState()
                                                              .friendsStoriesList
                                                              .elementAtOrNull(
                                                                  widget
                                                                      .groupIndex!)
                                                              ?.items
                                                              .elementAtOrNull(_model
                                                                  .currentStoryItemIndex)
                                                              ?.id ??
                                                          ''),
                                                  builder: (context, snap) {
                                                    final place =
                                                        snap.data ?? '';
                                                    if (place.isEmpty) {
                                                      return const SizedBox
                                                          .shrink();
                                                    }
                                                    return Row(
                                                      mainAxisSize:
                                                          MainAxisSize.min,
                                                      children: [
                                                        const Icon(
                                                            Icons
                                                                .location_on_outlined,
                                                            color: Colors.white,
                                                            size: 13),
                                                        const SizedBox(width: 2),
                                                        Flexible(
                                                          child: Text(place,
                                                              maxLines: 1,
                                                              overflow:
                                                                  TextOverflow
                                                                      .ellipsis,
                                                              style:
                                                                  const TextStyle(
                                                                color:
                                                                    Colors.white,
                                                                fontSize: 11.5,
                                                                shadows: [
                                                                  Shadow(
                                                                      blurRadius:
                                                                          2,
                                                                      color: Colors
                                                                          .black54)
                                                                ],
                                                              )),
                                                        ),
                                                      ],
                                                    );
                                                  },
                                                ),
                                              ].divide(SizedBox(height: 5.0)),
                                            ),
                                          ),
                                        ].divide(SizedBox(width: 10.0)),
                                      ),
                                    ),
                                    Row(
                                      mainAxisSize: MainAxisSize.max,
                                      children: [
                                        InkWell(
                                          splashColor: Colors.transparent,
                                          focusColor: Colors.transparent,
                                          hoverColor: Colors.transparent,
                                          highlightColor: Colors.transparent,
                                          onTap: () async {
                                            _menuOpen = true;
                                            _syncHold();
                                            final group = FFAppState()
                                                .friendsStoriesList
                                                .elementAtOrNull(
                                                    widget.groupIndex ?? 0);
                                            final result =
                                                await showGeneralDialog<String>(
                                              context: context,
                                              barrierDismissible: true,
                                              barrierLabel: 'menu',
                                              barrierColor: Colors.transparent,
                                              transitionDuration:
                                                  const Duration(
                                                      milliseconds: 150),
                                              pageBuilder: (ctx, _, __) =>
                                                  Material(
                                                type: MaterialType.transparency,
                                                child:
                                                    custom_widgets.OtherStoryMenu(
                                                  item: group?.items
                                                      .elementAtOrNull(_model
                                                          .currentStoryItemIndex),
                                                  ownerId: group?.userId ?? '',
                                                  ownerName:
                                                      group?.fullName ?? '',
                                                ),
                                              ),
                                            );
                                            _menuOpen = false;
                                            _syncHold();
                                            if (result == 'hidden' &&
                                                context.mounted) {
                                              context.safePop();
                                            }
                                          },
                                          child: Container(
                                            decoration: BoxDecoration(
                                              boxShadow: [
                                                BoxShadow(
                                                  blurRadius: 35.0,
                                                  color: Color(0x33000000),
                                                  offset: Offset(
                                                    0.0,
                                                    0.0,
                                                  ),
                                                )
                                              ],
                                            ),
                                            child: Icon(
                                              Icons.keyboard_control,
                                              color: Colors.white,
                                              size: 24.0,
                                            ),
                                          ),
                                        ),
                                        InkWell(
                                          splashColor: Colors.transparent,
                                          focusColor: Colors.transparent,
                                          hoverColor: Colors.transparent,
                                          highlightColor: Colors.transparent,
                                          onTap: () async {
                                            context.pop();
                                          },
                                          child: Container(
                                            decoration: BoxDecoration(
                                              boxShadow: [
                                                BoxShadow(
                                                  blurRadius: 35.0,
                                                  color: Color(0x33000000),
                                                  offset: Offset(
                                                    0.0,
                                                    0.0,
                                                  ),
                                                )
                                              ],
                                            ),
                                            child: Icon(
                                              Icons.close,
                                              color: Colors.white,
                                              size: 24.0,
                                            ),
                                          ),
                                        ),
                                      ].divide(SizedBox(width: 35.0)),
                                    ),
                                  ],
                                ),
                              ),
                              // Pushes the caption down so it sits right
                              // above the reply bar (not mid-screen).
                              const Spacer(),
                              // Caption of the photo / video story:
                              // 3 lines with "See more".
                              Builder(builder: (context) {
                                final it = FFAppState()
                                    .friendsStoriesList
                                    .elementAtOrNull(widget.groupIndex!)
                                    ?.items
                                    .elementAtOrNull(
                                        _model.currentStoryItemIndex);
                                final cap = (it?.mediaType ?? '') == 'text'
                                    ? ''
                                    : (it?.caption ?? '').trim();
                                if (cap.isEmpty) return const SizedBox.shrink();
                                return Padding(
                                  padding: const EdgeInsets.fromLTRB(
                                      18, 0, 18, 12),
                                  child: custom_widgets.ExpandableCaption(
                                    key: ValueKey(
                                        'cap-${widget.groupIndex}-${_model.currentStoryItemIndex}'),
                                    text: cap,
                                    textAlign: TextAlign.start,
                                    pauseStoryWhileOpen: true,
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 14.0,
                                      height: 1.6,
                                      fontWeight: FontWeight.w400,
                                      shadows: kOnMediaTextShadows,
                                    ),
                                  ),
                                );
                              }),
                              Container(
                                height: 80.0,
                                decoration: BoxDecoration(
                                  color: AppPalette.c(0x7FE0E3E7),
                                  borderRadius: BorderRadius.only(
                                    topLeft: Radius.circular(25.0),
                                    topRight: Radius.circular(25.0),
                                  ),
                                ),
                                child: Padding(
                                  padding: EdgeInsets.all(2.0),
                                  child: Column(
                                    mainAxisSize: MainAxisSize.max,
                                    children: [
                                      Padding(
                                        padding: EdgeInsetsDirectional.fromSTEB(
                                            10.0, 10.0, 10.0, 0.0),
                                        child: Row(
                                          mainAxisSize: MainAxisSize.max,
                                          mainAxisAlignment:
                                              MainAxisAlignment.spaceBetween,
                                          crossAxisAlignment:
                                              CrossAxisAlignment.center,
                                          children: [
                                            if ((FFAppState()
                                                        .friendsStoriesList
                                                        .elementAtOrNull(
                                                            widget.groupIndex!)
                                                        ?.items
                                                        .elementAtOrNull(_model
                                                            .currentStoryItemIndex))
                                                    ?.commentsEnabled ==
                                                true &&
                                                // Owner allows replies (Story Settings).
                                                actions.StoryOwnerPrefs
                                                    .allowsReplies(FFAppState()
                                                            .friendsStoriesList
                                                            .elementAtOrNull(
                                                                widget
                                                                    .groupIndex!)
                                                            ?.userId ??
                                                        ''))
                                              Expanded(
                                                child: Container(
                                                  width: double.infinity,
                                                  decoration: BoxDecoration(
                                                    color: AppPalette.c(0x7FE0E3E7),
                                                    borderRadius:
                                                        BorderRadius.circular(
                                                            30.0),
                                                    border: Border.all(
                                                      color: FlutterFlowTheme
                                                              .of(context)
                                                          .secondaryBackground,
                                                    ),
                                                  ),
                                                  child: Padding(
                                                    padding:
                                                        EdgeInsetsDirectional
                                                            .fromSTEB(5.0, 2.0,
                                                                15.0, 2.0),
                                                    child: Row(
                                                      mainAxisSize:
                                                          MainAxisSize.max,
                                                      crossAxisAlignment:
                                                          (FFCrossAxisAlignment
                                                                  .center)
                                                              .flutterValue,
                                                      textBaseline: TextBaseline
                                                          .alphabetic,
                                                      children: [
                                                        Expanded(
                                                          child: Container(
                                                            width:
                                                                double.infinity,
                                                            child:
                                                                TextFormField(
  textCapitalization: TextCapitalization.sentences,
                                                              controller: _model
                                                                  .textController,
                                                              focusNode: _model
                                                                  .textFieldFocusNode,
                                                              autofocus: false,
                                                              enabled: true,
                                                              obscureText:
                                                                  false,
                                                              decoration:
                                                                  InputDecoration(
                                                                isDense: true,
                                                                labelStyle: FlutterFlowTheme.of(
                                                                        context)
                                                                    .labelMedium
                                                                    .override(
                                                                      font: GoogleFonts
                                                                          .plusJakartaSans(
                                                                        fontWeight: FlutterFlowTheme.of(context)
                                                                            .labelMedium
                                                                            .fontWeight,
                                                                        fontStyle: FlutterFlowTheme.of(context)
                                                                            .labelMedium
                                                                            .fontStyle,
                                                                      ),
                                                                      letterSpacing:
                                                                          0.0,
                                                                      fontWeight: FlutterFlowTheme.of(
                                                                              context)
                                                                          .labelMedium
                                                                          .fontWeight,
                                                                      fontStyle: FlutterFlowTheme.of(
                                                                              context)
                                                                          .labelMedium
                                                                          .fontStyle,
                                                                    ),
                                                                hintText:
                                                                    FFLocalizations.of(
                                                                            context)
                                                                        .getText(
                                                                  'ei78t12t' /* Share your thoughts... */,
                                                                ),
                                                                hintStyle: FlutterFlowTheme.of(
                                                                        context)
                                                                    .labelMedium
                                                                    .override(
                                                                      font: GoogleFonts
                                                                          .plusJakartaSans(
                                                                        fontWeight: FlutterFlowTheme.of(context)
                                                                            .labelMedium
                                                                            .fontWeight,
                                                                        fontStyle: FlutterFlowTheme.of(context)
                                                                            .labelMedium
                                                                            .fontStyle,
                                                                      ),
                                                                      color: Colors.white70,
                                                                      letterSpacing:
                                                                          0.0,
                                                                      fontWeight: FlutterFlowTheme.of(
                                                                              context)
                                                                          .labelMedium
                                                                          .fontWeight,
                                                                      fontStyle: FlutterFlowTheme.of(
                                                                              context)
                                                                          .labelMedium
                                                                          .fontStyle,
                                                                    ),
                                                                enabledBorder:
                                                                    OutlineInputBorder(
                                                                  borderSide:
                                                                      BorderSide(
                                                                    color: Color(
                                                                        0x00000000),
                                                                    width: 1.0,
                                                                  ),
                                                                  borderRadius:
                                                                      BorderRadius
                                                                          .circular(
                                                                              8.0),
                                                                ),
                                                                focusedBorder:
                                                                    OutlineInputBorder(
                                                                  borderSide:
                                                                      BorderSide(
                                                                    color: Color(
                                                                        0x00000000),
                                                                    width: 1.0,
                                                                  ),
                                                                  borderRadius:
                                                                      BorderRadius
                                                                          .circular(
                                                                              8.0),
                                                                ),
                                                                errorBorder:
                                                                    OutlineInputBorder(
                                                                  borderSide:
                                                                      BorderSide(
                                                                    color: FlutterFlowTheme.of(
                                                                            context)
                                                                        .error,
                                                                    width: 1.0,
                                                                  ),
                                                                  borderRadius:
                                                                      BorderRadius
                                                                          .circular(
                                                                              8.0),
                                                                ),
                                                                focusedErrorBorder:
                                                                    OutlineInputBorder(
                                                                  borderSide:
                                                                      BorderSide(
                                                                    color: FlutterFlowTheme.of(
                                                                            context)
                                                                        .error,
                                                                    width: 1.0,
                                                                  ),
                                                                  borderRadius:
                                                                      BorderRadius
                                                                          .circular(
                                                                              8.0),
                                                                ),
                                                              ),
                                                              style: FlutterFlowTheme
                                                                      .of(context)
                                                                  .bodyMedium
                                                                  .override(
                                                                    font: GoogleFonts
                                                                        .plusJakartaSans(
                                                                      fontWeight: FlutterFlowTheme.of(
                                                                              context)
                                                                          .bodyMedium
                                                                          .fontWeight,
                                                                      fontStyle: FlutterFlowTheme.of(
                                                                              context)
                                                                          .bodyMedium
                                                                          .fontStyle,
                                                                    ),
                                                                    color: Colors.white,
                                                                    letterSpacing:
                                                                        0.0,
                                                                    fontWeight: FlutterFlowTheme.of(
                                                                            context)
                                                                        .bodyMedium
                                                                        .fontWeight,
                                                                    fontStyle: FlutterFlowTheme.of(
                                                                            context)
                                                                        .bodyMedium
                                                                        .fontStyle,
                                                                  ),
                                                              maxLines: 3,
                                                              minLines: 1,
                                                              cursorColor:
                                                                  Colors.white,
                                                              enableInteractiveSelection:
                                                                  true,
                                                              validator: _model
                                                                  .textControllerValidator
                                                                  .asValidator(
                                                                      context),
                                                            ),
                                                          ),
                                                        ),
                                                        InkWell(
                                                          splashColor: Colors
                                                              .transparent,
                                                          focusColor: Colors
                                                              .transparent,
                                                          hoverColor: Colors
                                                              .transparent,
                                                          highlightColor: Colors
                                                              .transparent,
                                                          onTap: () async {
                                                            await actions
                                                                .sendStoryInteraction(
                                                              currentUserUid,
                                                              FFAppState()
                                                                  .friendsStoriesList
                                                                  .elementAtOrNull(
                                                                      widget
                                                                          .groupIndex!)!
                                                                  .userId,
                                                              FFAppState()
                                                                  .friendsStoriesList
                                                                  .elementAtOrNull(
                                                                      widget
                                                                          .groupIndex!)!
                                                                  .items
                                                                  .elementAtOrNull(
                                                                      _model
                                                                          .currentStoryItemIndex)!
                                                                  .id,
                                                              (FFAppState()
                                                                      .friendsStoriesList
                                                                      .elementAtOrNull(
                                                                          widget
                                                                              .groupIndex!)
                                                                      ?.items
                                                                      .elementAtOrNull(
                                                                          _model
                                                                              .currentStoryItemIndex))
                                                                  ?.mediaUrl,
                                                              (FFAppState()
                                                                      .friendsStoriesList
                                                                      .elementAtOrNull(
                                                                          widget
                                                                              .groupIndex!)
                                                                      ?.items
                                                                      .elementAtOrNull(
                                                                          _model
                                                                              .currentStoryItemIndex))
                                                                  ?.mediaType,
                                                              _model
                                                                  .textController
                                                                  .text,
                                                            );
                                                            safeSetState(() {
                                                              _model
                                                                  .textController
                                                                  ?.clear();
                                                            });
                                                          },
                                                          child: Icon(
                                                            Icons.send_outlined,
                                                            color: FlutterFlowTheme
                                                                    .of(context)
                                                                .primaryText,
                                                            size: 24.0,
                                                          ),
                                                        ),
                                                      ].divide(SizedBox(
                                                          width: 10.0)),
                                                    ),
                                                  ),
                                                ),
                                              ),
                                            // Hidden while typing so the comment box widens.
                                            if (!_replyActive)
                                              AnimatedScale(
                                                scale:
                                                    _pop == 'laugh' ? 1.3 : 1.0,
                                                duration:
                                                    Duration(milliseconds: 220),
                                                curve: Curves.easeOutBack,
                                                child: AnimatedContainer(
                                                  duration: Duration(
                                                      milliseconds: 250),
                                                  width: 40.0,
                                                  height: 40.0,
                                                  decoration: BoxDecoration(
                                                    color: _myReactions
                                                            .contains('laugh')
                                                        ? AppPalette.c(0xFFE6D9F5)
                                                        : AppPalette.c(0x7FE0E3E7),
                                                    shape: BoxShape.circle,
                                                    border: Border.all(
                                                      color:
                                                          FlutterFlowTheme.of(
                                                                  context)
                                                              .alternate,
                                                    ),
                                                  ),
                                                  child: Align(
                                                    alignment:
                                                        AlignmentDirectional(
                                                            0.0, 0.0),
                                                    child: InkWell(
                                                      splashColor:
                                                          Colors.transparent,
                                                      focusColor:
                                                          Colors.transparent,
                                                      hoverColor:
                                                          Colors.transparent,
                                                      highlightColor:
                                                          Colors.transparent,
                                                      onTap: () async {
                                                        _bumpReaction('laugh');
                                                        await actions
                                                            .sendStoryInteraction(
                                                          currentUserUid,
                                                          FFAppState()
                                                              .friendsStoriesList
                                                              .elementAtOrNull(
                                                                  widget
                                                                      .groupIndex!)!
                                                              .userId,
                                                          FFAppState()
                                                              .friendsStoriesList
                                                              .elementAtOrNull(
                                                                  widget
                                                                      .groupIndex!)!
                                                              .items
                                                              .elementAtOrNull(
                                                                  _model
                                                                      .currentStoryItemIndex)!
                                                              .id,
                                                          (FFAppState()
                                                                  .friendsStoriesList
                                                                  .elementAtOrNull(
                                                                      widget
                                                                          .groupIndex!)
                                                                  ?.items
                                                                  .elementAtOrNull(
                                                                      _model
                                                                          .currentStoryItemIndex))
                                                              ?.mediaUrl,
                                                          (FFAppState()
                                                                  .friendsStoriesList
                                                                  .elementAtOrNull(
                                                                      widget
                                                                          .groupIndex!)
                                                                  ?.items
                                                                  .elementAtOrNull(
                                                                      _model
                                                                          .currentStoryItemIndex))
                                                              ?.mediaType,
                                                          '😂',
                                                        );
                                                      },
                                                      child: Text(
                                                        FFLocalizations.of(
                                                                context)
                                                            .getText(
                                                          '8kn59kjt' /* 😂 */,
                                                        ),
                                                        style:
                                                            FlutterFlowTheme.of(
                                                                    context)
                                                                .bodyMedium
                                                                .override(
                                                                  font: GoogleFonts
                                                                      .plusJakartaSans(
                                                                    fontWeight: FlutterFlowTheme.of(
                                                                            context)
                                                                        .bodyMedium
                                                                        .fontWeight,
                                                                    fontStyle: FlutterFlowTheme.of(
                                                                            context)
                                                                        .bodyMedium
                                                                        .fontStyle,
                                                                  ),
                                                                  fontSize:
                                                                      24.0,
                                                                  letterSpacing:
                                                                      0.0,
                                                                  fontWeight: FlutterFlowTheme.of(
                                                                          context)
                                                                      .bodyMedium
                                                                      .fontWeight,
                                                                  fontStyle: FlutterFlowTheme.of(
                                                                          context)
                                                                      .bodyMedium
                                                                      .fontStyle,
                                                                ),
                                                      ),
                                                    ).animateOnActionTrigger(
                                                        animationsMap[
                                                            'textOnActionTriggerAnimation1']!,
                                                        hasBeenTriggered:
                                                            hasTextTriggered1),
                                                  ),
                                                ),
                                              ),
                                            // Hidden while typing so the comment box widens.
                                            if (!_replyActive)
                                              AnimatedScale(
                                                scale: _pop == 'favorite'
                                                    ? 1.3
                                                    : 1.0,
                                                duration:
                                                    Duration(milliseconds: 220),
                                                curve: Curves.easeOutBack,
                                                child: AnimatedContainer(
                                                  duration: Duration(
                                                      milliseconds: 250),
                                                  width: 40.0,
                                                  height: 40.0,
                                                  decoration: BoxDecoration(
                                                    color:
                                                        _myReactions.contains(
                                                                'favorite')
                                                            ? AppPalette.c(0xFFE6D9F5)
                                                            : AppPalette.c(0x7FE0E3E7),
                                                    shape: BoxShape.circle,
                                                    border: Border.all(
                                                      color:
                                                          FlutterFlowTheme.of(
                                                                  context)
                                                              .alternate,
                                                    ),
                                                  ),
                                                  child: Align(
                                                    alignment:
                                                        AlignmentDirectional(
                                                            0.0, 0.0),
                                                    child: InkWell(
                                                      splashColor:
                                                          Colors.transparent,
                                                      focusColor:
                                                          Colors.transparent,
                                                      hoverColor:
                                                          Colors.transparent,
                                                      highlightColor:
                                                          Colors.transparent,
                                                      onTap: () async {
                                                        _bumpReaction(
                                                            'favorite');
                                                        await actions
                                                            .sendStoryInteraction(
                                                          currentUserUid,
                                                          FFAppState()
                                                              .friendsStoriesList
                                                              .elementAtOrNull(
                                                                  widget
                                                                      .groupIndex!)!
                                                              .userId,
                                                          FFAppState()
                                                              .friendsStoriesList
                                                              .elementAtOrNull(
                                                                  widget
                                                                      .groupIndex!)!
                                                              .items
                                                              .elementAtOrNull(
                                                                  _model
                                                                      .currentStoryItemIndex)!
                                                              .id,
                                                          (FFAppState()
                                                                  .friendsStoriesList
                                                                  .elementAtOrNull(
                                                                      widget
                                                                          .groupIndex!)
                                                                  ?.items
                                                                  .elementAtOrNull(
                                                                      _model
                                                                          .currentStoryItemIndex))
                                                              ?.mediaUrl,
                                                          (FFAppState()
                                                                  .friendsStoriesList
                                                                  .elementAtOrNull(
                                                                      widget
                                                                          .groupIndex!)
                                                                  ?.items
                                                                  .elementAtOrNull(
                                                                      _model
                                                                          .currentStoryItemIndex))
                                                              ?.mediaType,
                                                          '❤️',
                                                        );
                                                      },
                                                      child: Text(
                                                        FFLocalizations.of(
                                                                context)
                                                            .getText(
                                                          'vjxl3r1b' /* ❤️ */,
                                                        ),
                                                        style:
                                                            FlutterFlowTheme.of(
                                                                    context)
                                                                .bodyMedium
                                                                .override(
                                                                  font: GoogleFonts
                                                                      .plusJakartaSans(
                                                                    fontWeight: FlutterFlowTheme.of(
                                                                            context)
                                                                        .bodyMedium
                                                                        .fontWeight,
                                                                    fontStyle: FlutterFlowTheme.of(
                                                                            context)
                                                                        .bodyMedium
                                                                        .fontStyle,
                                                                  ),
                                                                  fontSize:
                                                                      24.0,
                                                                  letterSpacing:
                                                                      0.0,
                                                                  fontWeight: FlutterFlowTheme.of(
                                                                          context)
                                                                      .bodyMedium
                                                                      .fontWeight,
                                                                  fontStyle: FlutterFlowTheme.of(
                                                                          context)
                                                                      .bodyMedium
                                                                      .fontStyle,
                                                                ),
                                                      ),
                                                    ).animateOnActionTrigger(
                                                        animationsMap[
                                                            'textOnActionTriggerAnimation2']!,
                                                        hasBeenTriggered:
                                                            hasTextTriggered2),
                                                  ),
                                                ),
                                              ),
                                            // Hidden while typing so the comment box widens.
                                            if (!_replyActive)
                                              AnimatedScale(
                                                scale:
                                                    _pop == 'peace' ? 1.3 : 1.0,
                                                duration:
                                                    Duration(milliseconds: 220),
                                                curve: Curves.easeOutBack,
                                                child: AnimatedContainer(
                                                  duration: Duration(
                                                      milliseconds: 250),
                                                  width: 40.0,
                                                  height: 40.0,
                                                  decoration: BoxDecoration(
                                                    color: _myReactions
                                                            .contains('peace')
                                                        ? AppPalette.c(0xFFE6D9F5)
                                                        : AppPalette.c(0x7FE0E3E7),
                                                    shape: BoxShape.circle,
                                                    border: Border.all(
                                                      color:
                                                          FlutterFlowTheme.of(
                                                                  context)
                                                              .alternate,
                                                    ),
                                                  ),
                                                  child: Align(
                                                    alignment:
                                                        AlignmentDirectional(
                                                            0.0, 0.0),
                                                    child: InkWell(
                                                      splashColor:
                                                          Colors.transparent,
                                                      focusColor:
                                                          Colors.transparent,
                                                      hoverColor:
                                                          Colors.transparent,
                                                      highlightColor:
                                                          Colors.transparent,
                                                      onTap: () async {
                                                        _bumpReaction('peace');
                                                        await actions
                                                            .sendStoryInteraction(
                                                          currentUserUid,
                                                          FFAppState()
                                                              .friendsStoriesList
                                                              .elementAtOrNull(
                                                                  widget
                                                                      .groupIndex!)!
                                                              .userId,
                                                          FFAppState()
                                                              .friendsStoriesList
                                                              .elementAtOrNull(
                                                                  widget
                                                                      .groupIndex!)!
                                                              .items
                                                              .elementAtOrNull(
                                                                  _model
                                                                      .currentStoryItemIndex)!
                                                              .id,
                                                          (FFAppState()
                                                                  .friendsStoriesList
                                                                  .elementAtOrNull(
                                                                      widget
                                                                          .groupIndex!)
                                                                  ?.items
                                                                  .elementAtOrNull(
                                                                      _model
                                                                          .currentStoryItemIndex))
                                                              ?.mediaUrl,
                                                          (FFAppState()
                                                                  .friendsStoriesList
                                                                  .elementAtOrNull(
                                                                      widget
                                                                          .groupIndex!)
                                                                  ?.items
                                                                  .elementAtOrNull(
                                                                      _model
                                                                          .currentStoryItemIndex))
                                                              ?.mediaType,
                                                          '✌️',
                                                        );
                                                      },
                                                      child: FaIcon(
                                                        FaIconData(const IconData(
                                                            /* solidHandPeace */ 0xf25b,
                                                            fontFamily:
                                                                'FontAwesomeSolid',
                                                            fontPackage:
                                                                'font_awesome_flutter')),
                                                        color: FlutterFlowTheme
                                                                .of(context)
                                                            .secondaryBackground,
                                                        size: 24.0,
                                                      ),
                                                    ).animateOnActionTrigger(
                                                        animationsMap[
                                                            'iconOnActionTriggerAnimation']!,
                                                        hasBeenTriggered:
                                                            hasIconTriggered),
                                                  ),
                                                ),
                                              ),
                                          ].divide(SizedBox(width: 5.0)),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],
                      )),
                    ],
                  ),
                ),
              ],
            ),
            ),
          ),
        ));
  }
}
