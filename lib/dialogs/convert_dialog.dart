import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons/lucide_icons.dart';
import 'package:provider/provider.dart';

import '../l10n/strings.dart';
import '../providers/pdf_provider.dart';
import '../providers/settings_provider.dart';
import '../services/file_service.dart';
import '../services/pdf_service.dart';
import '../theme/app_theme.dart';
import '../widgets/common/choice_control.dart';
import '../utils/constants.dart';

/// Image conversion result
class ConvertResult {
  const ConvertResult({
    required this.pageIndices,
    required this.format,
    required this.dpi,
    required this.quality,
    required this.outputDir,
  });
  final List<int> pageIndices;
  final String format;
  final int dpi;
  final int quality;
  final String outputDir;
}

/// Image conversion dialog
Future<ConvertResult?> showConvertDialog(BuildContext context) {
  return showDialog<ConvertResult>(
    context: context,
    builder: (context) => const _ConvertDialog(),
  );
}

class _ConvertDialog extends StatefulWidget {
  const _ConvertDialog();

  @override
  State<_ConvertDialog> createState() => _ConvertDialogState();
}

class _ConvertDialogState extends State<_ConvertDialog> {
  int _pageSelection = 0; // 0: all, 1: current, 2: range
  int _formatSelection = 0; // index into supportedImageFormats
  int _dpiSelection = 2; // index: 0=72, 1=150, 2=300, 3=600, 4=custom
  double _quality = 85;
  final _rangeController = TextEditingController();
  final _customDpiController = TextEditingController(text: '300');

  static const _dpiPresets = [72, 150, 300, 600];

  @override
  void dispose() {
    _rangeController.dispose();
    _customDpiController.dispose();
    super.dispose();
  }

  List<int> _getPageIndices() {
    final pdf = context.read<PdfProvider>();
    switch (_pageSelection) {
      case 0:
        return List.generate(pdf.pageCount, (i) => i);
      case 1:
        return [pdf.currentPage - 1];
      case 2:
        return PdfService.parsePageRange(_rangeController.text, pdf.pageCount);
      default:
        return [];
    }
  }

  /// 선택된 DPI. 커스텀 입력이 비었거나 숫자가 아니면 null.
  int? _getDpi() {
    if (_dpiSelection < _dpiPresets.length) {
      return _dpiPresets[_dpiSelection];
    }
    return int.tryParse(_customDpiController.text.trim());
  }

  bool get _isJpegSelected =>
      AppConstants.supportedImageFormats[_formatSelection] == 'JPEG';

  Future<void> _onConvert() async {
    // Validate page range
    List<int> indices;
    try {
      indices = _getPageIndices();
    } on FormatException catch (e) {
      _showError(e.message);
      return;
    } on RangeError catch (e) {
      _showError('${e.message}');
      return;
    }

    if (indices.isEmpty) {
      _showError(S.of(context).selectPagesForConvert);
      return;
    }

    // Validate DPI
    final dpi = _getDpi();
    if (dpi == null || dpi < 1 || dpi > 2400) {
      _showError(S.of(context).dpiRangeError);
      return;
    }

    // Pick save directory
    final settings = context.read<SettingsProvider>();
    final dir = await FileService.pickSaveDirectory(
      initialDirectoryOverride:
          settings.saveMode == SaveLocationMode.fixedFolder
          ? settings.saveFolder
          : null,
    );
    if (dir == null || !mounted) return;

    Navigator.of(context).pop(
      ConvertResult(
        pageIndices: indices,
        format: AppConstants.supportedImageFormats[_formatSelection],
        dpi: dpi,
        quality: _quality.round(),
        outputDir: dir,
      ),
    );
  }

  void _showError(String message) {
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: context.colors.surfacePrimary,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppTheme.roundedXl),
        side: BorderSide(color: context.colors.borderSubtle),
      ),
      child: SizedBox(
        width: 520,
        height: 620,
        child: Column(
          children: [
            // Header (60px)
            _buildHeader(),
            Divider(height: 1, color: context.colors.borderSubtle),

            // Body (scrollable)
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(AppTheme.spacingXl),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _buildPageSelection(),
                    const SizedBox(height: AppTheme.spacingXl),
                    _buildFormatSelection(),
                    const SizedBox(height: AppTheme.spacingXl),
                    _buildDpiSelection(),
                    // 품질(압축률)은 JPEG에만 적용된다 — 다른 포맷에서는
                    // 인코더가 값을 무시하므로 슬라이더를 숨긴다.
                    if (_isJpegSelected) ...[
                      const SizedBox(height: AppTheme.spacingXl),
                      _buildQualitySlider(),
                    ],
                  ],
                ),
              ),
            ),

            Divider(height: 1, color: context.colors.borderSubtle),
            // Footer (59px)
            _buildFooter(),
          ],
        ),
      ),
    );
  }

  Widget _buildHeader() {
    final s = context.s;
    return Container(
      constraints: const BoxConstraints(minHeight: 60),
      padding: const EdgeInsets.symmetric(
        horizontal: AppTheme.spacingXl,
        vertical: AppTheme.spacingSm,
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              s.convertTitle,
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w700,
                color: context.colors.foregroundPrimary,
              ),
            ),
          ),
          const SizedBox(width: AppTheme.spacingSm),
          IconButton(
            onPressed: () => Navigator.of(context).pop(),
            icon: Icon(LucideIcons.x, size: 20, semanticLabel: s.close),
            color: context.colors.foregroundSecondary,
            tooltip: s.close,
          ),
        ],
      ),
    );
  }

  Widget _buildPageSelection() {
    final pdf = context.read<PdfProvider>();
    final s = context.s;
    final labels = [s.allPages, s.currentPage, s.pageRange];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: AppTheme.spacingXl,
          runSpacing: AppTheme.spacingXs,
          children: [
            Text(
              s.pageSelection,
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: context.colors.foregroundPrimary,
              ),
            ),
            Text(
              s.totalPages(pdf.pageCount),
              style: TextStyle(
                fontSize: 12,
                color: context.colors.foregroundMuted,
              ),
            ),
          ],
        ),
        const SizedBox(height: AppTheme.spacingSm),
        // 포맷/DPI 칩과 동일하게 Wrap 사용 — Row는 좁은 폭이나 긴 로케일
        // 문자열에서 가로 오버플로우가 난다.
        Wrap(
          spacing: AppTheme.spacingSm,
          runSpacing: AppTheme.spacingSm,
          children: List.generate(3, (i) {
            final selected = _pageSelection == i;
            return ChoiceControl(
              selected: selected,
              onTap: () => setState(() => _pageSelection = i),
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: AppTheme.spacingMd,
                  vertical: AppTheme.spacingSm,
                ),
                decoration: BoxDecoration(
                  color: selected
                      ? context.colors.accentPrimary
                      : context.colors.surfaceSecondary,
                  borderRadius: BorderRadius.circular(AppTheme.roundedMd),
                  border: Border.all(
                    color: selected
                        ? context.colors.accentPrimary
                        : context.colors.borderSubtle,
                  ),
                ),
                child: Text(
                  labels[i],
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
                    color: selected
                        ? context.colors.surfacePrimary
                        : context.colors.foregroundSecondary,
                  ),
                ),
              ),
            );
          }),
        ),
        if (_pageSelection == 2) ...[
          const SizedBox(height: AppTheme.spacingSm),
          TextField(
            controller: _rangeController,
            decoration: InputDecoration(
              hintText: s.rangeHint,
              hintStyle: TextStyle(
                color: context.colors.foregroundMuted,
                fontSize: 13,
              ),
              filled: true,
              fillColor: context.colors.surfaceSecondary,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(AppTheme.roundedMd),
                borderSide: BorderSide(color: context.colors.borderSubtle),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(AppTheme.roundedMd),
                borderSide: BorderSide(color: context.colors.borderSubtle),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(AppTheme.roundedMd),
                borderSide: BorderSide(color: context.colors.accentPrimary),
              ),
              contentPadding: const EdgeInsets.symmetric(
                horizontal: AppTheme.spacingMd,
                vertical: AppTheme.spacingSm,
              ),
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildFormatSelection() {
    final s = context.s;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          s.outputFormat,
          style: TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w600,
            color: context.colors.foregroundPrimary,
          ),
        ),
        const SizedBox(height: AppTheme.spacingSm),
        Wrap(
          spacing: AppTheme.spacingSm,
          runSpacing: AppTheme.spacingSm,
          children: List.generate(AppConstants.supportedImageFormats.length, (
            i,
          ) {
            final selected = _formatSelection == i;
            return ChoiceControl(
              selected: selected,
              onTap: () => setState(() => _formatSelection = i),
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: AppTheme.spacingMd,
                  vertical: AppTheme.spacingSm,
                ),
                decoration: BoxDecoration(
                  color: selected
                      ? context.colors.accentPrimary
                      : context.colors.surfaceSecondary,
                  borderRadius: BorderRadius.circular(AppTheme.roundedMd),
                  border: Border.all(
                    color: selected
                        ? context.colors.accentPrimary
                        : context.colors.borderSubtle,
                  ),
                ),
                child: Text(
                  AppConstants.supportedImageFormats[i],
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
                    color: selected
                        ? context.colors.surfacePrimary
                        : context.colors.foregroundSecondary,
                  ),
                ),
              ),
            );
          }),
        ),
      ],
    );
  }

  Widget _buildDpiSelection() {
    final s = context.s;
    final labels = [..._dpiPresets.map((d) => '$d'), s.customInput];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: AppTheme.spacingXl,
          runSpacing: AppTheme.spacingXs,
          children: [
            Text(
              s.resolutionDpi,
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: context.colors.foregroundPrimary,
              ),
            ),
            Text(
              _dpiSelection < _dpiPresets.length
                  ? '${_dpiPresets[_dpiSelection]}'
                  : '',
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: context.colors.foregroundSecondary,
              ),
            ),
          ],
        ),
        const SizedBox(height: AppTheme.spacingSm),
        Wrap(
          spacing: AppTheme.spacingSm,
          runSpacing: AppTheme.spacingSm,
          children: List.generate(labels.length, (i) {
            final selected = _dpiSelection == i;
            return ChoiceControl(
              selected: selected,
              onTap: () => setState(() => _dpiSelection = i),
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: AppTheme.spacingMd,
                  vertical: AppTheme.spacingSm,
                ),
                decoration: BoxDecoration(
                  color: selected
                      ? context.colors.accentPrimary
                      : context.colors.surfaceSecondary,
                  borderRadius: BorderRadius.circular(AppTheme.roundedMd),
                  border: Border.all(
                    color: selected
                        ? context.colors.accentPrimary
                        : context.colors.borderSubtle,
                  ),
                ),
                child: Text(
                  labels[i],
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
                    color: selected
                        ? context.colors.surfacePrimary
                        : context.colors.foregroundSecondary,
                  ),
                ),
              ),
            );
          }),
        ),
        if (_dpiSelection >= _dpiPresets.length) ...[
          const SizedBox(height: AppTheme.spacingSm),
          SizedBox(
            width: 120,
            child: TextField(
              controller: _customDpiController,
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              decoration: InputDecoration(
                hintText: s.dpiValue,
                hintStyle: TextStyle(
                  color: context.colors.foregroundMuted,
                  fontSize: 13,
                ),
                filled: true,
                fillColor: context.colors.surfaceSecondary,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(AppTheme.roundedMd),
                  borderSide: BorderSide(color: context.colors.borderSubtle),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(AppTheme.roundedMd),
                  borderSide: BorderSide(color: context.colors.borderSubtle),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(AppTheme.roundedMd),
                  borderSide: BorderSide(color: context.colors.accentPrimary),
                ),
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: AppTheme.spacingMd,
                  vertical: AppTheme.spacingSm,
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildQualitySlider() {
    final s = context.s;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Text(
              s.quality,
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: context.colors.foregroundPrimary,
              ),
            ),
            const Spacer(),
            Text(
              '${_quality.round()}%',
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: context.colors.foregroundSecondary,
              ),
            ),
          ],
        ),
        const SizedBox(height: AppTheme.spacingSm),
        SliderTheme(
          data: SliderTheme.of(context).copyWith(
            activeTrackColor: context.colors.accentPrimary,
            inactiveTrackColor: context.colors.borderSubtle,
            thumbColor: context.colors.accentPrimary,
            overlayColor: context.colors.accentPrimary.withValues(alpha: 0.15),
            trackHeight: 4,
          ),
          child: Slider(
            min: 1,
            max: 100,
            value: _quality,
            semanticFormatterCallback: (value) =>
                '${s.quality}: ${value.round()}%',
            onChanged: (v) => setState(() => _quality = v),
          ),
        ),
        Wrap(
          spacing: AppTheme.spacingMd,
          runSpacing: AppTheme.spacingXs,
          children: [
            Text(
              s.qualityLow,
              style: TextStyle(
                fontSize: 12,
                color: context.colors.foregroundMuted,
              ),
            ),
            Text(
              s.qualityHigh,
              style: TextStyle(
                fontSize: 12,
                color: context.colors.foregroundMuted,
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildFooter() {
    final s = context.s;
    return Container(
      height: 59,
      padding: const EdgeInsets.symmetric(horizontal: AppTheme.spacingXl),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          OutlinedButton(
            onPressed: () => Navigator.of(context).pop(),
            style: OutlinedButton.styleFrom(
              minimumSize: const Size(96, 40),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(AppTheme.roundedMd),
              ),
              side: BorderSide(color: context.colors.borderSubtle),
              foregroundColor: context.colors.foregroundSecondary,
            ),
            child: Text(s.cancel),
          ),
          const SizedBox(width: AppTheme.spacingSm),
          FilledButton.icon(
            onPressed: _onConvert,
            icon: const Icon(LucideIcons.image, size: 16),
            label: Text(
              s.convertAction,
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
            style: FilledButton.styleFrom(
              backgroundColor: context.colors.accentPrimary,
              foregroundColor: context.colors.surfacePrimary,
              minimumSize: const Size(120, 40),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(AppTheme.roundedMd),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
