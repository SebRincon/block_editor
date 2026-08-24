library;

import 'package:flutter/widgets.dart';

/// Immutable input passed to a host-provided image renderer.
///
/// [location] is the opaque value serialized by the document (for example an
/// HTTPS URL or `attachment://…` reference). The block editor never resolves
/// it to a filesystem path.
@immutable
final class ImageBlockRenderRequest {
  const ImageBlockRenderRequest({
    required this.source,
    required this.location,
    required this.alt,
    required this.fit,
  });

  final String source;
  final String location;
  final String alt;
  final BoxFit fit;
}

/// Lets a host render image locations understood only by that host.
///
/// Return null to retain the built-in network/local/pending renderer.
typedef ImageBlockBuilder =
    Widget? Function(BuildContext context, ImageBlockRenderRequest request);

/// Configuration for ImageBlock.
///
/// Supply an instance via BlockEditorScope to customise image rendering
/// behaviour. All fields are optional — when null the block uses its own
/// internal defaults.
@immutable
final class ImageBlockConfig {
  /// Creates an [ImageBlockConfig].
  const ImageBlockConfig({
    this.onUploadRequested,
    this.onError,
    this.onLoading,
    this.builder,
    this.scale = 1.0,
    this.borderRadius = BorderRadius.zero,
    this.fit = BoxFit.contain,
  });

  /// Called when the block requests an upload for a local file path.
  ///
  /// The host app performs the upload and returns the resulting network URL.
  /// The block emits a CustomBlockEvent with `eventType: 'image_upload_requested'`
  /// to trigger this flow.
  final Future<String> Function(String localPath)? onUploadRequested;

  /// Builder for the widget shown when the image fails to load.
  final Widget Function(BuildContext context, Object error)? onError;

  /// Builder for the widget shown while the image is loading.
  final Widget Function(BuildContext context)? onLoading;

  /// Optional resolver for opaque or host-owned image locations.
  final ImageBlockBuilder? builder;

  /// The scale factor applied to the rendered image.
  final double scale;

  /// The border radius applied to the image container.
  final BorderRadius borderRadius;

  /// How the image should be inscribed into its allocated space.
  final BoxFit fit;

  /// Returns a copy of this config with the given fields replaced.
  ImageBlockConfig copyWith({
    Future<String> Function(String localPath)? onUploadRequested,
    Widget Function(BuildContext context, Object error)? onError,
    Widget Function(BuildContext context)? onLoading,
    ImageBlockBuilder? builder,
    double? scale,
    BorderRadius? borderRadius,
    BoxFit? fit,
  }) {
    return ImageBlockConfig(
      onUploadRequested: onUploadRequested ?? this.onUploadRequested,
      onError: onError ?? this.onError,
      onLoading: onLoading ?? this.onLoading,
      builder: builder ?? this.builder,
      scale: scale ?? this.scale,
      borderRadius: borderRadius ?? this.borderRadius,
      fit: fit ?? this.fit,
    );
  }
}
