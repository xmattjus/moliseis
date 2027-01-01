import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:moliseis/domain/models/admin_selected_asset.dart';
import 'package:moliseis/domain/models/admin_submission_status.dart';
import 'package:moliseis/ui/admin/submissions/view_models/admin_submission_editor_view_model.dart';
import 'package:moliseis/ui/content_submission/widgets/content_submission_add_asset_button.dart';
import 'package:moliseis/ui/content_submission/widgets/content_submission_asset_list_item.dart';
import 'package:moliseis/ui/content_submission/widgets/content_submission_file_thumbnail.dart';
import 'package:moliseis/ui/core/ui/custom_circular_progress_indicator.dart';
import 'package:moliseis/ui/core/ui/media/app_network_image.dart';
import 'package:moliseis/ui/core/ui/media/image_error_placeholder.dart';
import 'package:moliseis/ui/core/ui/text_section_divider.dart';
import 'package:moliseis/ui/core/utils/content_submission_asset_size.dart';
import 'package:moliseis/utils/constants.dart';
import 'package:moliseis/utils/result.dart';

/// Presents Admin media state while the Screen owns all command dispatch.
class AdminSubmissionMediaSection extends StatelessWidget {
  /// Reads one owner snapshot; callbacks retain the Screen's activation guards.
  const AdminSubmissionMediaSection({
    required this.viewModel,
    required this.onAdd,
    required this.onRemoveSelected,
    required this.onRemoveAsset,
    super.key,
  });

  /// Existing state owner, observed by the enclosing Screen only.
  final AdminSubmissionEditorViewModel viewModel;

  /// Screen-owned picker admission, including unfocus and activation checks.
  final VoidCallback onAdd;

  /// Removes the original selected image through its current owner.
  final ValueChanged<AdminSelectedAsset> onRemoveSelected;

  /// Opens the Screen-owned confirmation for a remote asset association.
  final ValueChanged<int> onRemoveAsset;

  @override
  Widget build(BuildContext context) {
    if (viewModel.isEditMode &&
        !viewModel.hasLoadedDetail &&
        viewModel.photos.selected.isEmpty) {
      return const SizedBox.shrink();
    }
    final status = viewModel.status;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const TextSectionDivider('Foto'),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 8,
            children: [
              Text('${viewModel.photos.count} / $kMaximumSubmissionAssetCount'),
              // The reply to an Update does not say which photos there are.
              if (viewModel.photos.hasCapacity == null &&
                  !viewModel.changesBlocked &&
                  !viewModel.operations.mutationRunning)
                const Text(
                  'Il numero di foto non è verificato. '
                  'Salva di nuovo per aggiungerne altre.',
                ),
              if (viewModel.photos.selected.any(
                viewModel.photos.isAssociationMissing,
              ))
                const Text(
                  'La presenza remota di una foto confermata '
                  'non è verificata. '
                  'La foto è ancora selezionata. Puoi rimuoverla '
                  'o verificare di nuovo lo stato remoto.',
                ),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  ...viewModel.photos.selected.map(
                    (asset) => ContentSubmissionAssetListItem(
                      key: ValueKey('admin_selected_${asset.digest}'),
                      image: _AdminSelectedAssetPreview(
                        key: ValueKey((
                          viewModel,
                          viewModel.activation?.generation,
                          asset.owner,
                          asset.digest,
                        )),
                        viewModel: viewModel,
                        asset: asset,
                      ),
                      removeButtonSize: 48,
                      showRemoveIcon: viewModel.operations.canAdmit,
                      onRemove: viewModel.operations.mutationRunning
                          ? null
                          : () => onRemoveSelected(asset),
                    ),
                  ),
                  ...viewModel.photos.remote.map(
                    (asset) => ContentSubmissionAssetListItem(
                      key: ValueKey<String>(
                        'admin_submission_asset_${asset.id}',
                      ),
                      image: AppNetworkImage(
                        url: asset.url,
                        width: contentSubmissionAssetSize.width,
                        height: contentSubmissionAssetSize.height,
                      ),
                      removeButtonSize: 48,
                      showRemoveIcon: status == AdminSubmissionStatus.pending,
                      onRemove:
                          viewModel.changesBlocked ||
                              !viewModel.operations.canAdmit
                          ? null
                          : () => onRemoveAsset(asset.id),
                    ),
                  ),
                  if ((!viewModel.isEditMode ||
                          status == AdminSubmissionStatus.pending) &&
                      viewModel.photos.hasCapacity == true &&
                      viewModel.operations.canAdmit)
                    ContentSubmissionAddAssetButton(
                      key: const ValueKey<String>('admin_submission_add_asset'),
                      onPressed: onAdd,
                    ),
                  if (viewModel.operations.mutationRunning)
                    const Padding(
                      padding: EdgeInsets.all(24),
                      child: CustomCircularProgressIndicator(size: 36),
                    ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Retains resolution for the keyed owner, activation and private file.
class _AdminSelectedAssetPreview extends StatefulWidget {
  const _AdminSelectedAssetPreview({
    required this.viewModel,
    required this.asset,
    required super.key,
  });

  final AdminSubmissionEditorViewModel viewModel;
  final AdminSelectedAsset asset;

  @override
  State<_AdminSelectedAssetPreview> createState() =>
      _AdminSelectedAssetPreviewState();
}

class _AdminSelectedAssetPreviewState
    extends State<_AdminSelectedAssetPreview> {
  late final Future<Result<File>> _resolution;

  @override
  void initState() {
    super.initState();
    _resolution = widget.viewModel.photos.selectedFile(widget.asset);
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<Result<File>>(
    future: _resolution,
    builder: (context, snapshot) => switch (snapshot.data) {
      Success<File>(:final value) => ContentSubmissionFileThumbnail(
        file: value,
      ),
      _ => SizedBox.fromSize(
        size: contentSubmissionAssetSize,
        child: snapshot.connectionState == ConnectionState.done
            ? const ImageErrorPlaceholder()
            : const Icon(Icons.image),
      ),
    },
  );
}
