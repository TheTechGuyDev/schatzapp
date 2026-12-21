import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/widgets.dart';
import '/custom_code/widgets/app_palette.dart';

/// True when [src] is not a real photo: empty, "null", or one of the old
/// stock-photo placeholder links. Those show the purple person icon.
bool isNoPhotoUrl(String? src) {
  final u = (src ?? '').trim().toLowerCase();
  return u.isEmpty ||
      u == 'null' ||
      u.contains('unsplash.com') ||
      u.contains('picsum.photos');
}

/// Purple person icon on a light purple circle (dark purple in dark mode).
ImageProvider noPhotoProvider() => AssetImage(AppPalette.dark
    ? 'assets/images/no_avatar_dark.png'
    : 'assets/images/no_avatar_light.png');

/// Drop-in replacement for [Image.network] that keeps a copy on the device,
/// so avatars, photos and story images still show with no internet.
Image cachedNetworkImage(
  String src, {
  Key? key,
  double scale = 1.0,
  ImageFrameBuilder? frameBuilder,
  ImageLoadingBuilder? loadingBuilder,
  ImageErrorWidgetBuilder? errorBuilder,
  String? semanticLabel,
  bool excludeFromSemantics = false,
  double? width,
  double? height,
  Color? color,
  Animation<double>? opacity,
  BlendMode? colorBlendMode,
  BoxFit? fit,
  AlignmentGeometry alignment = Alignment.center,
  ImageRepeat repeat = ImageRepeat.noRepeat,
  Rect? centerSlice,
  bool matchTextDirection = false,
  bool gaplessPlayback = false,
  FilterQuality filterQuality = FilterQuality.medium,
  bool isAntiAlias = false,
  Map<String, String>? headers,
  int? cacheWidth,
  int? cacheHeight,
}) {
  final noPhoto = isNoPhotoUrl(src);
  return Image(
    key: key,
    image: noPhoto
        ? noPhotoProvider()
        : ResizeImage.resizeIfNeeded(
            cacheWidth,
            cacheHeight,
            CachedNetworkImageProvider(src, scale: scale, headers: headers),
          ),
    frameBuilder: frameBuilder,
    loadingBuilder: loadingBuilder,
    errorBuilder: errorBuilder,
    semanticLabel: semanticLabel,
    excludeFromSemantics: excludeFromSemantics,
    width: width,
    height: height,
    color: color,
    opacity: opacity,
    colorBlendMode: colorBlendMode,
    fit: fit,
    alignment: alignment,
    repeat: repeat,
    centerSlice: centerSlice,
    matchTextDirection: matchTextDirection,
    gaplessPlayback: gaplessPlayback,
    filterQuality: filterQuality,
    isAntiAlias: isAntiAlias,
  );
}

/// Drop-in replacement for [NetworkImage] with an on-device cache.
ImageProvider cachedNetworkImageProvider(String url,
        {double scale = 1.0, Map<String, String>? headers}) =>
    isNoPhotoUrl(url)
        ? noPhotoProvider()
        : CachedNetworkImageProvider(url, scale: scale, headers: headers);
