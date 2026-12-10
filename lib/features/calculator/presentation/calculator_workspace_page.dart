import 'dart:convert';
import 'dart:math' as math;
//import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../core/auth/auth_session.dart';
import '../../../core/http/admin_resource_repository.dart';
import '../../../core/http/api_client.dart';
import '../../../core/navigation/admin_providers.dart';
import '../../../core/navigation/admin_registry.dart';
import '../../../core/models/admin_resource.dart';
import '../../../core/ui/dialog_message.dart';
import '../../../core/ui/json_view_card.dart';
import '../../../core/ui/media_preview_dialog.dart';
import '../../../core/ui/top_notification.dart';
import '../data/calculator_models.dart';
import '../data/calculator_repository.dart';
import '../data/roof_geometry_calculation.dart';
import 'calculator_providers.dart';
import 'calculator_message_dropdown.dart';
import 'customer_sync_status_button.dart';
import 'model_geometry_preview.dart';
import 'quote_documents_button.dart';
import 'quote_submit_button.dart';
import 'quote_integrations_panel.dart';
import 'quote_status_button.dart';

const _steps = <_StepDefinition>[
  _StepDefinition('product', 'Product', Icons.inventory_2_outlined),
  _StepDefinition('template', 'Template', Icons.account_tree_outlined),
  _StepDefinition('model', 'Model', Icons.view_in_ar_outlined),
  _StepDefinition('color', 'Color', Icons.palette_outlined),
  _StepDefinition('dimensions', 'Dimensions', Icons.straighten_outlined),
  _StepDefinition('covering', 'Covering', Icons.layers_outlined),
  _StepDefinition('markise', 'Markise', Icons.blinds_outlined),
  _StepDefinition('set_contents', 'Set contents', Icons.view_list_outlined),
  _StepDefinition('accessory', 'Accessory', Icons.build_outlined),
  _StepDefinition('options', 'Options', Icons.tune_outlined),
  _StepDefinition('delivery', 'Delivery', Icons.local_shipping_outlined),
  _StepDefinition('summary', 'Summary', Icons.summarize_outlined),
];

final _moneyFormat = NumberFormat.currency(locale: 'de_DE', symbol: '€');
const _customRalOptionCode = '__custom_ral__';
const _uncoatedProfileColorCode = 'BLANK';
const _staticBeamPositionOptions = <CalculatorOption>[
  CalculatorOption(id: 'rear_wall', code: 'rear_wall', label: 'Hinten+Wand'),
  CalculatorOption(id: 'under_gutter', code: 'under_gutter', label: 'Unter Rinne'),
  CalculatorOption(id: 'front_overhang', code: 'front_overhang', label: 'Überstand vorne'),
  CalculatorOption(id: 'wall_extension', code: 'wall_extension', label: 'Wanderweiterung'),
];
final _catalogMediaFutureCache = <String, Future<ApiBinaryResponse>>{};

Future<ApiBinaryResponse> _catalogMediaFuture(
  AdminResourceRepository repository,
  String fileId,
) {
  return _catalogMediaFutureCache.putIfAbsent(
    fileId,
    () => repository.viewMediaFile(fileId),
  );
}

class CalculatorWorkspacePage extends ConsumerStatefulWidget {
  const CalculatorWorkspacePage({super.key});

  @override
  ConsumerState<CalculatorWorkspacePage> createState() => _CalculatorWorkspacePageState();
}

class _CalculatorWorkspacePageState extends ConsumerState<CalculatorWorkspacePage> {
  var _selectedStep = 0;
  var _isSavingQuote = false;
  SavedQuote? _savedQuote;
  CalculatorResult? _calculatedResult;
  String? _calculatedPriceSignature;
  int? _highlightedModuleIndex;
  int? _highlightedGlassFieldIndex;
  String? _highlightedManufacturingFieldKind;

  @override
  Widget build(BuildContext context) {
    final contextAsync = ref.watch(calculatorContextProvider);
    final draft = ref.watch(calculatorDraftProvider);
    final resultAsync = ref.watch(calculatorResultProvider);
    final loadedQuote = ref.watch(loadedQuoteProvider);
    final AsyncValue<String?> quoteNumberPreview =
        _selectedStep > 0 && loadedQuote == null
            ? ref.watch(calculatorQuoteNumberPreviewProvider)
            : const AsyncValue.data(null);
    final isWide = MediaQuery.sizeOf(context).width >= 1280;
    final currentResult = resultAsync.asData?.value;
    final calculatedPriceSignature = _priceSignatureForResult(
      currentResult,
      loadedQuote,
    );
    final needsRecalculation = currentResult != null &&
        calculatedPriceSignature != null &&
        _priceSignature(draft) != calculatedPriceSignature;

    return contextAsync.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (error, _) => _ErrorCard(
        title: 'Calculator context failed',
        message: '$error',
        onRetry: () => ref.invalidate(calculatorContextProvider),
      ),
      data: (calculatorContext) {
        final selectedTemplate = calculatorContext.templates
            .where((entry) => entry.id == draft.templateId)
            .cast<CalculatorTemplateOption?>()
            .firstOrNull;

        final roofModelState = _roofModelStateFor(
          calculatorContext,
          draft,
          selectedTemplate,
        );
        final disabledStepKeys = <String>{
          if (!roofModelState.required) 'model',
        };
        final activeSteps = (draft.isEinzelteile ? _steps.where((step) => const {'product', 'template', 'options', 'delivery', 'summary'}.contains(step.key)).map((step) => step.key == 'options' ? const _StepDefinition('options', 'Positionen', Icons.tune_outlined) : step) : _steps)
            .where((step) => step.key != 'covering' || draft.coveringEnabled)
            .where((step) => step.key != 'markise' || draft.markiseEnabled)
            .toList(growable: false);
        final buyerContact = calculatorContext.buyerContactFor(draft);
        final calculationNumber = loadedQuote?.quoteNo ?? quoteNumberPreview.asData?.value;
        final isCalculationSaved = loadedQuote != null && !draft.differsFromLoadedQuote(loadedQuote);
        final canCalculate = draft.templateId != null && (draft.isEinzelteile ? draft.options.isNotEmpty &&
            (!draft.reclamation || (draft.reclamationReason ?? '').trim().isNotEmpty) : (
            draft.widthMm != null &&
            draft.depthMm != null &&
            roofModelState.isSelected(draft.modelCode) &&
            (!roofModelState.required || draft.roofAngleDeg != null ||
                ((draft.roofRearHeightMm ?? draft.heightMm) != null && draft.roofFrontHeightMm != null)) &&
            (draft.colorCode ?? '').trim().isNotEmpty));
        final effectiveSelectedStep =
            _selectedStep.clamp(0, activeSteps.length - 1).toInt();
        final currentStepKey = activeSteps[effectiveSelectedStep].key;
        final currentStepValidationMessage = _stepValidationMessage(
          currentStepKey,
          draft,
          roofModelState,
        );

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _Header(
              calculationNumber: calculationNumber,
              isCalculationSaved: isCalculationSaved,
              selectedIndex: effectiveSelectedStep,
              steps: activeSteps,
              disabledStepKeys: disabledStepKeys,
              draft: draft,
              buyerContact: buyerContact,
              onStepSelected: (index) => _selectStep(
                context,
                activeSteps,
                index,
                roofModelState,
              ),
              onNewCalculation: () => _confirmNewCalculation(context),
              onRefresh: () => _confirmClearContext(context),
            ),
            const SizedBox(height: 16),
            Expanded(
              child: isWide
                  ? Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Expanded(
                          flex: 3,
                          child: _StepCard(
                            selectedStep: effectiveSelectedStep,
                            steps: activeSteps,
                            calculatorContext: calculatorContext,
                            draft: draft,
                            selectedTemplate: selectedTemplate,
                            onNext: () => _moveStep(
                              context,
                              activeSteps,
                              disabledStepKeys,
                              roofModelState,
                              1,
                            ),
                            onBack: () => _moveStep(
                              context,
                              activeSteps,
                              disabledStepKeys,
                              roofModelState,
                              -1,
                            ),
                            canAdvance: currentStepValidationMessage == null,
                            onAdvanceBlocked: () => _showStepValidationWarning(
                              context,
                              currentStepValidationMessage,
                            ),
                            onCalculate: ({String? successMessage}) => _calculate(
                              context,
                              successMessage: successMessage,
                            ),
                            onModelChanged: (value) => _changeModel(context, value),
                            canCalculate: canCalculate,
                            roofModelState: roofModelState,
                            isLoadedCalculation: loadedQuote != null,
                            onModuleFocusChanged: (value) => setState(() {
                              _highlightedModuleIndex = value;
                              _highlightedGlassFieldIndex = null;
                              _highlightedManufacturingFieldKind = null;
                            }),
                            onGlassFieldFocusChanged: (value) => setState(() {
                              _highlightedGlassFieldIndex = value;
                              _highlightedManufacturingFieldKind = value == null ? null : 'glass';
                            }),
                            onManufacturingFieldFocusChanged: (kind, fieldIndex) => setState(() {
                              _highlightedGlassFieldIndex = fieldIndex;
                              _highlightedManufacturingFieldKind = fieldIndex == null ? null : kind;
                            }),
                            onPostsDialogClosed: _commitPostPositions,
                          ),
                        ),
                        const SizedBox(width: 16),
                        Expanded(
                          flex: 2,
                          child: _ResultPanel(
                            resultAsync: resultAsync,
                            draft: draft,
                            calculatorContext: calculatorContext,
                            roofModelState: roofModelState,
                            selectedStep: effectiveSelectedStep,
                            highlightedModuleIndex: _highlightedModuleIndex,
                            highlightedGlassFieldIndex: _highlightedGlassFieldIndex,
                            highlightedManufacturingFieldKind: _highlightedManufacturingFieldKind,
                            mediaRepository: ref.read(resourceRepositoryProvider),
                            loadedQuote: loadedQuote,
                            savedQuote: _savedQuote,
                            calculationNumber: calculationNumber,
                            isCalculationSaved: isCalculationSaved,
                            needsRecalculation: needsRecalculation,
                            isSavingQuote: _isSavingQuote,
                            onSaveQuote: () => _showSaveQuoteDialog(context),
                            onReloadQuote: () => _reloadSavedQuote(context),
                            documentsRepository: ref.read(calculatorRepositoryProvider),
                            onQuoteSubmitted: _quoteSubmitted,
                            onQuoteStatusChanged: _quoteStatusChanged,
                          ),
                        ),
                      ],
                    )
                  : Column(
                      children: [
                        Expanded(
                          child: _StepCard(
                            selectedStep: effectiveSelectedStep,
                            steps: activeSteps,
                            calculatorContext: calculatorContext,
                            draft: draft,
                            selectedTemplate: selectedTemplate,
                            onNext: () => _moveStep(
                              context,
                              activeSteps,
                              disabledStepKeys,
                              roofModelState,
                              1,
                            ),
                            onBack: () => _moveStep(
                              context,
                              activeSteps,
                              disabledStepKeys,
                              roofModelState,
                              -1,
                            ),
                            canAdvance: currentStepValidationMessage == null,
                            onAdvanceBlocked: () => _showStepValidationWarning(
                              context,
                              currentStepValidationMessage,
                            ),
                            onCalculate: ({String? successMessage}) => _calculate(
                              context,
                              successMessage: successMessage,
                            ),
                            onModelChanged: (value) => _changeModel(context, value),
                            canCalculate: canCalculate,
                            roofModelState: roofModelState,
                            isLoadedCalculation: loadedQuote != null,
                            onModuleFocusChanged: (value) => setState(() {
                              _highlightedModuleIndex = value;
                              _highlightedGlassFieldIndex = null;
                              _highlightedManufacturingFieldKind = null;
                            }),
                            onGlassFieldFocusChanged: (value) => setState(() {
                              _highlightedGlassFieldIndex = value;
                              _highlightedManufacturingFieldKind = value == null ? null : 'glass';
                            }),
                            onManufacturingFieldFocusChanged: (kind, fieldIndex) => setState(() {
                              _highlightedGlassFieldIndex = fieldIndex;
                              _highlightedManufacturingFieldKind = fieldIndex == null ? null : kind;
                            }),
                            onPostsDialogClosed: _commitPostPositions,
                          ),
                        ),
                        const SizedBox(height: 12),
                        SizedBox(
                          height: 360,
                          child: _ResultPanel(
                            resultAsync: resultAsync,
                            draft: draft,
                            calculatorContext: calculatorContext,
                            roofModelState: roofModelState,
                            selectedStep: effectiveSelectedStep,
                            highlightedModuleIndex: _highlightedModuleIndex,
                            highlightedGlassFieldIndex: _highlightedGlassFieldIndex,
                            highlightedManufacturingFieldKind: _highlightedManufacturingFieldKind,
                            mediaRepository: ref.read(resourceRepositoryProvider),
                            loadedQuote: loadedQuote,
                            savedQuote: _savedQuote,
                            calculationNumber: calculationNumber,
                            isCalculationSaved: isCalculationSaved,
                            needsRecalculation: needsRecalculation,
                            isSavingQuote: _isSavingQuote,
                            onSaveQuote: () => _showSaveQuoteDialog(context),
                            onReloadQuote: () => _reloadSavedQuote(context),
                            documentsRepository: ref.read(calculatorRepositoryProvider),
                            onQuoteSubmitted: _quoteSubmitted,
                            onQuoteStatusChanged: _quoteStatusChanged,
                          ),
                        ),
                      ],
                    ),
            ),
          ],
        );
      },
    );
  }

  void _selectStep(
    BuildContext context,
    List<_StepDefinition> steps,
    int index,
    _RoofModelStepState roofModelState,
  ) {
    final target = index.clamp(0, steps.length - 1).toInt();
    if (target > _selectedStep) {
      for (var stepIndex = 0; stepIndex < target; stepIndex++) {
        final message = _stepValidationMessage(
          steps[stepIndex].key,
          ref.read(calculatorDraftProvider),
          roofModelState,
        );
        if (message != null) {
          _showStepValidationWarning(context, message);
          return;
        }
      }
    }

    final key = steps[target].key;
    if (target == 0) {
      ref.invalidate(calculatorQuoteNumberPreviewProvider);
    }
    final current = _selectedStep.clamp(0, steps.length - 1).toInt();
    if (target > current) {
      // Background integrations configured for leaving this step (calculator_auto_integrations).
      final draft = ref.read(calculatorDraftProvider);
      ref.read(customerSyncProvider.notifier).leaveStep(
            steps[current].key,
            templateId: draft.templateId,
            organizationId: draft.organizationId,
          );
    }
    setState(() {
      _selectedStep = target;
      if (key != 'set_contents') {
        _highlightedGlassFieldIndex = null;
      }
      if (!{'dimensions', 'set_contents', 'covering', 'markise'}.contains(key)) {
        _highlightedModuleIndex = null;
      }
    });
  }

  void _moveStep(
    BuildContext context,
    List<_StepDefinition> steps,
    Set<String> disabledStepKeys,
    _RoofModelStepState roofModelState,
    int direction,
  ) {
    var next = _selectedStep;

    while (true) {
      next += direction;
      if (next < 0 || next >= steps.length) {
        next = next.clamp(0, steps.length - 1).toInt();
        break;
      }

      if (!disabledStepKeys.contains(steps[next].key)) {
        break;
      }
    }

    _selectStep(context, steps, next, roofModelState);
  }

  void _showStepValidationWarning(BuildContext context, String? message) {
    if (message == null || !context.mounted) return;
    showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Complete the current step'),
        content: DialogMessage(message),
        actions: [
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('OK'),
          ),
        ],
      ),
    );
  }

  // "Rinnenstöße und Pfosten" closed: the calculation takes the moved posts (they change neither price nor BOM), so
  // the 3D view draws its GLB once for them and print uses them; the server picture already follows each move.
  void _commitPostPositions() {
    final result = ref.read(calculatorResultProvider).asData?.value;
    final input = result?.raw['input'];
    if (result == null || input is! Map || input['roof'] is! Map) return;
    final roof = ref.read(calculatorDraftProvider).toCalculationJson()['roof'];
    final positions = (roof is Map ? roof['post_positions'] : null) ?? const [];
    if (geometryPreviewPostsKey(geometryPreviewPostParams(positions)) ==
        geometryPreviewPostsKey(geometryPreviewPostParams(input['roof']['post_positions']))) {
      return;
    }
    final patched = CalculatorResult.fromJson({
      ...result.raw,
      'input': {
        ...input,
        'roof': {...(input['roof'] as Map), 'post_positions': positions},
      },
    });
    // Same price signature: post positions are not part of it.
    if (identical(result, _calculatedResult)) _calculatedResult = patched;
    ref.read(calculatorResultProvider.notifier).setData(patched);
  }

  String? _priceSignatureForResult(
    CalculatorResult? result,
    LoadedQuote? loadedQuote,
  ) {
    if (result == null) return null;
    if (identical(result, _calculatedResult) && _calculatedPriceSignature != null) {
      return _calculatedPriceSignature;
    }
    if (loadedQuote != null) {
      return _priceSignature(
        CalculatorDraft.fromCalculationJson(
          loadedQuote.input,
          productFamilyId: loadedQuote.productFamilyId,
        ),
      );
    }

    final rawInput = result.raw['input'];
    if (rawInput is! Map) return null;
    return _priceSignature(
      CalculatorDraft.fromCalculationJson(
        Map<String, dynamic>.from(rawInput),
      ),
    );
  }

  Future<void> _changeModel(BuildContext context, String? value) async {
    final draft = ref.read(calculatorDraftProvider);
    final normalized = value?.trim();
    final nextModel = normalized == null || normalized.isEmpty ? null : normalized;
    if (nextModel == draft.modelCode) return;

    final currentResult = ref.read(calculatorResultProvider).asData?.value;
    final hasSetContents = draft.setContents.any((tab) => tab.items.isNotEmpty);
    final hasAccessories = currentResult?.derivedAccessories.isNotEmpty == true;
    final notifier = ref.read(calculatorDraftProvider.notifier);
    if (!hasSetContents && !hasAccessories) {
      notifier.setModel(nextModel);
      return;
    }

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Change model and recalculate?'),
        content: const DialogMessage(
          'The existing Set contents and Accessory result depend on the selected model. '
          'After the change, the full server calculation will rebuild Set contents and recalculate the result.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Recalculate'),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return;

    notifier.setModel(nextModel, preserveSetContents: nextModel != null);
    if (nextModel == null) return;

    try {
      await _calculate(
        context,
        successMessage: 'Model and set contents updated; server data recalculated and loaded.',
      );
    } catch (error) {
      if (!context.mounted) return;
      showTopNotification(
        context,
        'Model recalculation failed: $error',
        type: TopNotificationType.error,
      );
    }
  }

  Future<void> _confirmNewCalculation(BuildContext context) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('Start new calculation?'),
        content: const DialogMessage(
          'Current calculator input will be cleared. Unsaved changes will be lost.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton.icon(
            onPressed: () => Navigator.of(context).pop(true),
            icon: const Icon(Icons.add_circle_outline),
            label: const Text('New calculation'),
          ),
        ],
      ),
    );

    if (confirmed != true || !context.mounted) return;

    ref.read(loadedQuoteProvider.notifier).clear();
    ref.read(calculatorDraftProvider.notifier).reset();
    ref.read(calculatorResultProvider.notifier).clear();

    setState(() {
      _selectedStep = 0;
      _savedQuote = null;
      _calculatedResult = null;
      _calculatedPriceSignature = null;
    });

    showTopNotification(
      context,
      'New calculation started.',
      type: TopNotificationType.success,
    );
  }

  Future<void> _confirmClearContext(BuildContext context) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Clear calculator context?'),
        content: const DialogMessage(
          'The calculator context will be reloaded and the current calculation result will be cleared. Your entered configuration stays in the workspace.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton.icon(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            icon: const Icon(Icons.layers_clear_outlined),
            label: const Text('Clear context'),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return;

    ref.invalidate(calculatorContextProvider);
    ref.read(calculatorResultProvider.notifier).clear();
    setState(() {
      _savedQuote = null;
      _calculatedResult = null;
      _calculatedPriceSignature = null;
    });
  }

  bool _validateKommissionName(BuildContext context) {
    final value = ref.read(calculatorDraftProvider).quoteNoExternal?.trim() ?? '';
    if (value.isNotEmpty) return true;
    setState(() => _selectedStep = 0);
    showTopNotification(
      context,
      'Fill Kommission name first.',
      type: TopNotificationType.error,
    );
    return false;
  }

  Future<CalculatorResult> _requestServerCalculation(
    CalculatorDraft draft, {
    required bool clearSavedQuote,
  }) async {
    if (clearSavedQuote) {
      setState(() {
        _savedQuote = null;
        _calculatedResult = null;
        _calculatedPriceSignature = null;
      });
    }

    final resultNotifier = ref.read(calculatorResultProvider.notifier);
    resultNotifier.setLoading();
    try {
      final result = await ref.read(calculatorRepositoryProvider).calculate(draft);
      final rawInput = result.raw['input'];
      if (rawInput is Map && rawInput.containsKey('completion_week')) {
        final rawWeek = rawInput['completion_week'];
        final completionWeek = rawWeek is num
            ? rawWeek.toInt()
            : int.tryParse('${rawWeek ?? ''}');
        if (completionWeek != draft.completionWeek) {
          ref.read(calculatorDraftProvider.notifier).setCompletionWeek(completionWeek);
        }
      }
      // Empty width, depth, Höhe UKW / UKR: the fields show the values the server calculated.
      if (rawInput is Map) {
        ref.read(calculatorDraftProvider.notifier).fillCalculatedDimensions(rawInput);
      }
      // The server switches the Statikträger on at a profile cut (not switched off by hand): the switch follows.
      final rawRoof = rawInput is Map ? rawInput['roof'] : null;
      if (rawRoof is Map && rawRoof['add_static_beam_assembly'] == true && !draft.addStaticBeamAssembly) {
        ref.read(calculatorDraftProvider.notifier).setAddStaticBeamAssembly(true);
      }
      final rawSetContents = result.raw['setContents'] ?? result.raw['set_contents'];
      if (rawSetContents is List &&
          (draft.setContents.isNotEmpty || result.setContents.isNotEmpty)) {
        ref.read(calculatorDraftProvider.notifier).setSetContents(
              result.setContents,
              // Only an actually populated accessory list is authoritative
              // enough to prune overrides against.
              knownDerivedAccessorySegmentIds: result.derivedAccessories.isEmpty
                  ? null
                  : _derivedAccessorySegmentIds(result.derivedAccessories),
            );
      }
      final priceSignature = _priceSignature(ref.read(calculatorDraftProvider));
      if (mounted) {
        setState(() {
          _calculatedResult = result;
          _calculatedPriceSignature = priceSignature;
        });
      }
      resultNotifier.setData(result);
      return result;
    } catch (error, stackTrace) {
      resultNotifier.setError(error, stackTrace);
      rethrow;
    }
  }

  Future<void> _calculate(
    BuildContext context, {
    String? successMessage,
  }) async {
    final draft = ref.read(calculatorDraftProvider);
    if (!_validateKommissionName(context)) return;
    if (draft.templateId == null) {
      showTopNotification(
        context,
        'Select a template first.',
        type: TopNotificationType.error,
      );
      return;
    }

    try {
      await _requestServerCalculation(draft, clearSavedQuote: true);
      if (!context.mounted) return;
      showTopNotification(
        context,
        successMessage ?? 'Server calculation finished; server result data loaded.',
        type: TopNotificationType.success,
      );
    } catch (error) {
      if (!context.mounted) return;
      showTopNotification(
        context,
        'Server calculation failed: $error',
        type: TopNotificationType.error,
      );
    }
  }

  Future<void> _showSaveQuoteDialog(BuildContext context) async {
    if (!_validateKommissionName(context)) return;
    final canSaveCalculation = ref.read(calculatorResultProvider).maybeWhen(
      data: (value) => value != null,
      error: (_, __) => true,
      orElse: () => false,
    );
    if (!canSaveCalculation) {
      showTopNotification(
        context,
        'Run the server calculation before saving the quote.',
        type: TopNotificationType.error,
      );
      return;
    }

    final draft = ref.read(calculatorDraftProvider);
    final loadedQuote = ref.read(loadedQuoteProvider);

    final mode = await showDialog<SaveQuoteMode>(
      context: context,
      builder: (_) => _SaveQuoteModeDialog(
        loadedQuote: loadedQuote,
        inPlaceMode: draft.inPlaceSaveModeFor(loadedQuote),
      ),
    );

    if (mode == null || !context.mounted) return;
    await _saveQuote(context, mode);
  }

  // "Reload": the saved data of the loaded quote back into the calculator; unsaved changes are discarded.
  Future<void> _reloadSavedQuote(BuildContext context) async {
    final quoteId = ref.read(loadedQuoteProvider)?.id ?? _savedQuote?.id;
    if (quoteId == null || quoteId.isEmpty) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Reload saved quote?'),
        content: const DialogMessage(
          'The saved data of this quote is loaded into the calculator again. Unsaved changes are discarded.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton.icon(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            icon: const Icon(Icons.restore),
            label: const Text('Reload'),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return;

    try {
      final quote = await ref.read(calculatorRepositoryProvider).loadQuoteForWorkspace(quoteId);
      if (!mounted || !context.mounted) return;
      ref.read(loadedQuoteProvider.notifier).set(quote);
      ref.read(calculatorDraftProvider.notifier).loadQuote(quote);
      final result = quote.resultJson == null ? null : CalculatorResult.fromJson(quote.resultJson!);
      setState(() {
        _calculatedResult = result;
        _calculatedPriceSignature = result == null
            ? null
            : _priceSignature(CalculatorDraft.fromCalculationJson(quote.input, productFamilyId: quote.productFamilyId));
      });
      if (result == null) {
        ref.read(calculatorResultProvider.notifier).clear();
      } else {
        ref.read(calculatorResultProvider.notifier).setData(result);
      }
      showTopNotification(context, 'Saved quote reloaded: ${quote.quoteNo}', type: TopNotificationType.success);
    } catch (error) {
      if (!context.mounted) return;
      showTopNotification(context, 'Reload of the saved quote failed: $error', type: TopNotificationType.error);
    }
  }


  Future<void> _saveQuote(BuildContext context, SaveQuoteMode mode) async {
    final loadedQuote = ref.read(loadedQuoteProvider);

    SavedQuote? persistedQuote;
    setState(() => _isSavingQuote = true);
    try {
      var draft = ref.read(calculatorDraftProvider);
      final calculatorContext = ref
          .read(calculatorContextProvider)
          .asData
          ?.value;
      if (calculatorContext == null) {
        throw StateError('Calculator context is not ready.');
      }

      // Require a calculation for the current draft before saving it.
      var serverResult = ref.read(calculatorResultProvider).asData?.value;
      if (serverResult == null) {
        throw StateError('Calculate the configuration before saving.');
      }
      if (_priceSignature(draft) !=
          _priceSignatureForResult(
            serverResult,
            ref.read(loadedQuoteProvider),
          )) {
        throw StateError(
          'The configuration changed after the last calculation. Recalculate before saving.',
        );
      }

      final repository = ref.read(calculatorRepositoryProvider);
      final savedQuote = await repository.saveQuote(
        draft,
        mode: mode,
        baseQuoteId: mode == SaveQuoteMode.asNew ? null : loadedQuote?.id,
      );
      persistedQuote = savedQuote;
      final persisted = await repository.loadQuoteForWorkspace(savedQuote.id);
      if (!mounted || !context.mounted) return;
      ref.read(loadedQuoteProvider.notifier).set(persisted);
      ref.read(calculatorDraftProvider.notifier).loadQuote(persisted);
      setState(() => _savedQuote = savedQuote);
      draft = CalculatorDraft.fromCalculationJson(
        persisted.input,
        productFamilyId: persisted.productFamilyId,
      );
      serverResult = persisted.resultJson == null
          ? null
          : CalculatorResult.fromJson(persisted.resultJson!);
      if (serverResult == null) {
        throw StateError('Saved calculation has no result.');
      }
      // Show the saved result now, so a failed preview step below does not
      // leave the workspace on the pre-save result (false "recalculate").
      _calculatedResult = serverResult;
      _calculatedPriceSignature = _priceSignature(draft);
      ref.read(calculatorResultProvider.notifier).setData(serverResult);
      if (draft.isEinzelteile) {
        showTopNotification(context, 'Einzelteile gespeichert.', type: TopNotificationType.success);
        return;
      }

      final selectedTemplate = calculatorContext.templates
          .where((entry) => entry.id == draft.templateId)
          .cast<CalculatorTemplateOption?>()
          .firstOrNull;
      final roofModelState = _roofModelStateFor(
        calculatorContext,
        draft,
        selectedTemplate,
      );
      final previewData = _geometryPreviewRenderDataFor(
        draft: draft,
        calculatorContext: calculatorContext,
        roofModelState: roofModelState,
        result: serverResult,
      );
      final markiseSegments = _geometryPreviewMarkiseSegments(
        draft: draft,
        calculatorContext: calculatorContext,
        roofCalculation: previewData.roofCalculation,
        result: serverResult,
      );
      final colorPreview = _colorPreviewDataFor(
        calculatorContext,
        draft.colorCode,
      );
      final dealerOption = _calculatorOrganizationOption(
        calculatorContext,
        draft.organizationId,
      );
      final b2bOption = _calculatorRelatedCustomerOption(
        calculatorContext,
        draft.relatedCustomerId,
      );
      final dealerContact = _calculatorContactForOption(dealerOption);
      final previewContact = b2bOption == null
          ? dealerContact
          : _calculatorContactForOption(b2bOption);
      final dealerPreviewName = _calculatorPartyShortCustomerLabel(
        dealerOption,
      );
      final b2bPreviewName = b2bOption == null
          ? null
          : _calculatorPartyShortCustomerLabel(b2bOption);
      final handoverTypeCode = draft.handoverTypeCode?.trim();
      final handover =
          (calculatorContext.references['handover_types'] ?? const [])
              .where(
                (option) =>
                    option.code == handoverTypeCode ||
                    option.id == handoverTypeCode,
              )
              .cast<CalculatorOption?>()
              .firstOrNull;
      final calculationNumber = savedQuote.quoteNo;
      final previewSavedAt = savedQuote.createdAt;
      final currentUser = geometryPreviewCurrentUserLabel(
        ref.read(authSessionProvider),
      );
      final geometryPreviewPrintSettings =
          (await repository.fetchPrintDialogData(savedQuote.id))
              .geometryPreviewSettings;
      final includeGeometryWarnings =
          geometryPreviewPrintSettings.includeWarnings;
      final expandedWarnings = _flattenWarningMessages(
        _calculatorWarningMessagesByStep(
          draft: draft,
          result: serverResult,
        ),
      );
      final mediaRepository = ref.read(resourceRepositoryProvider);
      final humanImage = await loadGeometryPreviewHumanImage(mediaRepository);
      // Server roof isometry (system setting geometry_preview.calculator.roof_renderer = server): the small template
      // picture and the roof of the large preview come from the server; on an error they are drawn here.
      final smallScale = geometryPreviewPrintSettings.smallPreviewScale;
      var serverRoof = <String, Uint8List>{};
      if (calculatorContext.previewRoofRenderer == 'server') {
        try {
          serverRoof = await repository.renderRoofPreviewImages(
            serverResult.raw,
            views: const ['geometry_roof', 'geometry_small'],
            scale: math.max(2, smallScale),
          );
        } catch (_) {}
      }
      final serverSmallPng = serverRoof['geometry_small'];
      final geometryScale = serverSmallPng == null ? smallScale : math.max(2, smallScale);
      final geometryPng = serverSmallPng ?? await renderGeometryOnlyPreviewPng(
        modelCode: draft.modelCode,
        modelLabel: previewData.selectedModel?.label,
        widthMm: draft.widthMm,
        depthMm: draft.depthMm,
        heightMm: draft.heightMm,
        defaultHeightMm: selectedTemplate?.defaultHeightMm,
        geometryParams: geometryPreviewParamsFromDraft(draft),
        modules: draft.setContents,
        coveringName: previewData.coveringName,
        calculatedModules: previewData.roofCalculation.modules,
        wallMounted: draft.wallMounted,
        postCount: previewData.postCount,
        roofAngleDeg: previewData.roofCalculation.angleDeg ?? draft.roofAngleDeg,
        rearHeightMm: draft.roofRearHeightMm ?? draft.heightMm,
        frontHeightMm: draft.roofFrontHeightMm,
        humanImage: humanImage,
        rasterScale: smallScale,
      );
      if (!mounted || !context.mounted) return;
      final expandedPreview = ModelGeometryPreview(
        mediaRepository: mediaRepository,
        modelCode: draft.modelCode,
        modelLabel: previewData.selectedModel?.label,
        widthMm: draft.widthMm,
        depthMm: draft.depthMm,
        heightMm: draft.heightMm,
        defaultHeightMm: selectedTemplate?.defaultHeightMm,
        geometryParams: geometryPreviewParamsFromDraft(draft),
        modules: draft.setContents,
        moduleRoles: _moduleRolesFor(previewData.selectedModel),
        calculatedModules: previewData.roofCalculation.modules,
        calculationNumber: calculationNumber,
        korrekturNo: persisted.korrekturNo,
        calculationSavedAt: previewSavedAt,
        buyerName: dealerPreviewName,
        b2bPartnerName: b2bPreviewName,
        buyerContactName: previewContact.contactName,
        buyerEmail: previewContact.email,
        buyerPhone: previewContact.phone,
        weights: serverResult.weights,
        deliveryName: handover?.label ?? handoverTypeCode,
        completionWeek: draft.completionWeek,
        colorCode: colorPreview?.displayCode,
        colorSwatchColor: colorPreview?.color,
        isSpecialColor: colorPreview != null && !colorPreview.isStandard,
        coveringName: previewData.coveringName,
        coveringSummary: previewData.coveringSummary,
        markiseSegments: markiseSegments,
        staticBeam: previewData.roofCalculation.staticBeam,
        wallMounted: draft.wallMounted,
        postCount: previewData.postCount,
        quoteNotes: draft.externalNotes,
        roofAngleDeg: previewData.roofCalculation.angleDeg ?? draft.roofAngleDeg,
        rearHeightMm: draft.roofRearHeightMm ?? draft.heightMm,
        frontHeightMm: draft.roofFrontHeightMm,
        roofParameters: selectedTemplate?.roofParameters ?? const {},
        warnings: expandedWarnings,
      );
      final expandedGeometryPng = await renderExpandedGeometryPreviewPng(
        context: context,
        currentUser: currentUser,
        preview: expandedPreview,
        includeWarnings: includeGeometryWarnings,
        stablePrintTextLayout: true,
        serverRoofPng: serverRoof['geometry_roof'],
      );
      final uploadedGeometry = await mediaRepository.uploadMediaFile(
        filename:
            'geometry_${DateTime.now().toUtc().millisecondsSinceEpoch}.png',
        contentType: 'image/png',
        dataBase64: base64Encode(geometryPng),
        purpose: 'quotes/geometry-preview',
        metadata: {
          'variant': 'geometry_only',
          'quote_id': savedQuote.id,
          'width': geometryOnlyPreviewWidth * geometryScale,
          'height': geometryOnlyPreviewHeight * geometryScale,
          'logical_width': geometryOnlyPreviewWidth,
          'logical_height': geometryOnlyPreviewHeight,
          'model_code': draft.modelCode,
          'quote_no_external': draft.quoteNoExternal,
        },
      );
      final geometryPreviewFileId =
          uploadedGeometry['id']?.toString().trim() ?? '';
      if (geometryPreviewFileId.isEmpty) {
        throw StateError('Geometry preview upload returned no file id.');
      }

      final uploadedExpandedGeometry = await mediaRepository.uploadMediaFile(
        filename:
            'geometry_preview_${DateTime.now().toUtc().millisecondsSinceEpoch}.png',
        contentType: 'image/png',
        dataBase64: base64Encode(expandedGeometryPng),
        purpose: 'quotes/geometry-preview-expanded',
        metadata: {
          'variant': 'geometry_expanded',
          'quote_id': savedQuote.id,
          'render_version': 4,
          'width': expandedGeometryPreviewRasterWidth,
          'height': expandedGeometryPreviewRasterHeight,
          'logical_width': expandedGeometryPreviewWidth,
          'logical_height': expandedGeometryPreviewHeight,
          'model_code': draft.modelCode,
          'quote_no_external': draft.quoteNoExternal,
          'warnings_included': includeGeometryWarnings,
          'qr_included': true,
          'auxiliary_images_included': true,
        },
      );
      final expandedGeometryPreviewFileId =
          uploadedExpandedGeometry['id']?.toString().trim() ?? '';
      if (expandedGeometryPreviewFileId.isEmpty) {
        throw StateError(
          'Expanded geometry preview upload returned no file id.',
        );
      }

      // Schematic preview (technical drawing) of roof calculations for print batches.
      String? schematicPreviewFileId;
      if ((draft.modelCode?.trim().isNotEmpty ?? false) &&
          selectedTemplate?.geometryPreviewIsRoof != false) {
        if (!context.mounted) return;
        final schematicPng = await renderExpandedSchematicPreviewPng(
          context: context,
          preview: expandedPreview,
        );
        final uploadedSchematic = await mediaRepository.uploadMediaFile(
          filename:
              'schematic_preview_${DateTime.now().toUtc().millisecondsSinceEpoch}.png',
          contentType: 'image/png',
          dataBase64: base64Encode(schematicPng),
          purpose: 'quotes/schematic-preview',
          metadata: {
            'variant': 'schematic',
            'quote_id': savedQuote.id,
            'width': expandedGeometryPreviewRasterWidth,
            'height': expandedGeometryPreviewRasterHeight,
            'logical_width': expandedGeometryPreviewWidth,
            'logical_height': expandedGeometryPreviewHeight,
            'model_code': draft.modelCode,
            'quote_no_external': draft.quoteNoExternal,
          },
        );
        schematicPreviewFileId = uploadedSchematic['id']?.toString().trim();
        if (schematicPreviewFileId == null || schematicPreviewFileId.isEmpty) {
          throw StateError('Schematic preview upload returned no file id.');
        }
      }

      await repository.saveQuotePrintAssets(
        savedQuote.id,
        geometryPreviewFileId: geometryPreviewFileId,
        expandedGeometryPreviewFileId: expandedGeometryPreviewFileId,
        expandedGeometryPreviewWarnings: expandedWarnings,
        expandedGeometryPreviewWarningsIncluded: includeGeometryWarnings,
        schematicPreviewFileId: schematicPreviewFileId,
      );
      final savedLoadedQuote = await repository.loadQuoteForWorkspace(
        savedQuote.id,
      );

      if (!mounted || !context.mounted) return;

      ref.read(loadedQuoteProvider.notifier).set(savedLoadedQuote);
      ref.read(calculatorDraftProvider.notifier).loadQuote(savedLoadedQuote);

      final loadedResult = savedLoadedQuote.resultJson == null
          ? null
          : CalculatorResult.fromJson(savedLoadedQuote.resultJson!);
      if (loadedResult == null) {
        _calculatedResult = null;
        _calculatedPriceSignature = null;
        ref.read(calculatorResultProvider.notifier).clear();
      } else {
        _calculatedResult = loadedResult;
        _calculatedPriceSignature = _priceSignature(
          CalculatorDraft.fromCalculationJson(
            savedLoadedQuote.input,
            productFamilyId: savedLoadedQuote.productFamilyId,
          ),
        );
        ref.read(calculatorResultProvider.notifier).setData(loadedResult);
      }

      setState(() => _savedQuote = savedQuote);
      showTopNotification(
        context,
        'Server data calculated, saved and loaded ${mode.label}: ${savedLoadedQuote.quoteNo}',
        type: TopNotificationType.success,
      );
    } catch (error) {
      if (!context.mounted) return;
      showTopNotification(
        context,
        persistedQuote == null
            ? 'Server calculation or quote save failed: $error'
            : 'Quote ${persistedQuote.quoteNo} was saved, but its print preview could not be completed: $error',
        type: TopNotificationType.error,
      );
    } finally {
      if (mounted) {
        setState(() => _isSavingQuote = false);
      }
    }
  }

  // Submit / status change only write the quote status server-side. Reloading
  // the whole quote here would replace the loaded quote object, refetch the
  // calculator context and rebuild the result tabs while the user is still
  // working on the draft, so only the status is applied locally.
  void _applyQuoteStatus(String quoteId, String statusCode, {String? orderTypeCode}) {
    final normalized = statusCode.trim();
    if (normalized.isEmpty) return;
    ref.read(loadedQuoteProvider.notifier).updateStatusCode(normalized, orderTypeCode: orderTypeCode);
    final saved = _savedQuote;
    if (saved == null || saved.id != quoteId || saved.statusCode == normalized) {
      return;
    }
    setState(() {
      _savedQuote = SavedQuote(
        id: saved.id,
        quoteNo: saved.quoteNo,
        statusCode: normalized,
        createdAt: saved.createdAt,
      );
    });
  }

  Future<void> _quoteSubmitted(QuoteSubmitResult result) async {
    if (!mounted) return;
    _applyQuoteStatus(result.quoteId, result.statusCode, orderTypeCode: result.orderTypeCode);
  }

  Future<void> _quoteStatusChanged(QuoteStatusChangeResult result) async {
    if (!mounted) return;
    _applyQuoteStatus(result.quoteId, result.statusCode, orderTypeCode: result.orderTypeCode);
  }

}

String _buyerDisplayName(CalculatorBuyerContact contact) {
  final customerNumber = contact.customerNumber?.trim() ?? '';
  final organizationName = contact.organizationName?.trim() ?? '';
  if (customerNumber.isEmpty) return organizationName;
  if (organizationName.isEmpty) return customerNumber;
  return '$customerNumber, $organizationName';
}

CalculatorOption? _calculatorOrganizationOption(
  CalculatorContext context,
  String? organizationId,
) {
  final id = organizationId?.trim() ?? '';
  if (id.isEmpty) return null;
  return context.organizations.where((entry) => entry.id == id).firstOrNull;
}

CalculatorOption? _calculatorRelatedCustomerOption(
  CalculatorContext context,
  String? relationId,
) {
  final id = relationId?.trim() ?? '';
  if (id.isEmpty) return null;
  return context.relatedCustomers.where((entry) => entry.id == id).firstOrNull;
}

CalculatorBuyerContact _calculatorContactForOption(CalculatorOption? option) {
  if (option == null) return const CalculatorBuyerContact();
  final raw = option.raw;
  String? text(Object? value) {
    final normalized = value == null ? '' : '$value'.trim();
    return normalized.isEmpty ? null : normalized;
  }

  return CalculatorBuyerContact(
    customerNumber: text(raw['customer_number']),
    organizationName:
        text(raw['legal_name']) ?? text(raw['display_name']) ?? option.label,
    contactName: text(raw['configurator_contact_full_name']),
    email: text(raw['configurator_contact_email']),
    phone: text(raw['configurator_contact_phone']),
  );
}

String _calculatorPartyShortCustomerLabel(CalculatorOption? option) {
  if (option == null) return '—';
  final raw = option.raw;
  String text(Object? value) => value == null ? '' : '$value'.trim();
  final name = [
    text(raw['short_name']),
    text(raw['display_name']),
    text(raw['legal_name']),
    option.label.trim(),
  ].firstWhere((value) => value.isNotEmpty, orElse: () => '—');
  final customerNumber = [
    text(raw['customer_number']),
    text(raw['customer_no']),
    text(raw['kundennummer']),
  ].firstWhere((value) => value.isNotEmpty, orElse: () => '');
  return customerNumber.isEmpty ? name : '$name - $customerNumber';
}

class _Header extends StatelessWidget {
  const _Header({
    required this.onRefresh,
    required this.onNewCalculation,
    required this.calculationNumber,
    required this.isCalculationSaved,
    required this.selectedIndex,
    required this.steps,
    required this.disabledStepKeys,
    required this.draft,
    required this.buyerContact,
    required this.onStepSelected,
  });

  final VoidCallback onRefresh;
  final VoidCallback onNewCalculation;
  final String? calculationNumber;
  final bool isCalculationSaved;
  final int selectedIndex;
  final List<_StepDefinition> steps;
  final Set<String> disabledStepKeys;
  final CalculatorDraft draft;
  final CalculatorBuyerContact buyerContact;
  final ValueChanged<int> onStepSelected;

  @override
  Widget build(BuildContext context) {
    final buyerName = _buyerDisplayName(buyerContact);
    final buyerContactDetails = [
      buyerContact.contactName,
      buyerContact.email,
      buyerContact.phone,
    ]
        .whereType<String>()
        .map((value) => value.trim())
        .where((value) => value.isNotEmpty)
        .join(' · ');

    return LayoutBuilder(
      builder: (context, constraints) {
        final left = Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            SizedBox(
              width: 60,
              height: 60,
              child: Center(
                child: Icon(
                  Icons.build_circle_outlined,
                  size: 60,
                  color: Theme.of(context).colorScheme.primary,
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: SizedBox(
                height: 40,
                child: _StepScroller(
                  selectedIndex: selectedIndex,
                  steps: steps,
                  disabledStepKeys: disabledStepKeys,
                  draft: draft,
                  onSelect: onStepSelected,
                ),
              ),
            ),
            const SizedBox(width: 12),
            OutlinedButton.icon(
              onPressed: onNewCalculation,
              icon: const Icon(Icons.add_circle_outline),
              label: const Text('New calculation'),
            ),
            const SizedBox(width: 8),
            IconButton(
              tooltip: 'Clear the context',
              onPressed: onRefresh,
              icon: const Icon(Icons.layers_clear_outlined),
            ),
          ],
        );
        final actions = SelectionArea(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
            if (buyerName.isNotEmpty || buyerContactDetails.isNotEmpty) ...[
              const SizedBox(height: 6),
              Padding(
                padding: const EdgeInsets.only(left: 18),
                child: SizedBox(
                  width: double.infinity,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (buyerName.isNotEmpty)
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.baseline,
                          textBaseline: TextBaseline.alphabetic,
                          children: [
                            Expanded(
                              child: Text(
                                buyerName,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                                      fontWeight: FontWeight.w700,
                                    ),
                              ),
                            ),
                            if ((calculationNumber ?? '').trim().isNotEmpty) ...[
                              const SizedBox(width: 16),
                              Flexible(
                                child: Align(
                                  alignment: Alignment.centerRight,
                                  child: Tooltip(
                                    message: isCalculationSaved
                                        ? 'Saved and unchanged'
                                        : 'Not saved or contains unsaved changes',
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                                      decoration: BoxDecoration(
                                        color: Theme.of(context)
                                            .colorScheme
                                            .surfaceContainerHighest
                                            .withValues(alpha: 0.55),
                                        borderRadius: BorderRadius.circular(10),
                                        border: Border.all(
                                          color: Theme.of(context).colorScheme.outlineVariant,
                                        ),
                                      ),
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Icon(
                                            isCalculationSaved
                                                ? Icons.check_circle_outline
                                                : Icons.edit_outlined,
                                            size: 20,
                                            color: isCalculationSaved
                                                ? Colors.green.shade700
                                                : Theme.of(context).colorScheme.tertiary,
                                          ),
                                          const SizedBox(width: 8),
                                          Flexible(
                                            child: Text(
                                              calculationNumber!.trim(),
                                              maxLines: 1,
                                              textAlign: TextAlign.right,
                                              overflow: TextOverflow.ellipsis,
                                              style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                                                    fontWeight: FontWeight.w700,
                                                    color: Theme.of(context)
                                                        .colorScheme
                                                        .onSurfaceVariant,
                                                  ),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                      if (buyerName.isNotEmpty && buyerContactDetails.isNotEmpty)
                        const SizedBox(height: 2),
                      if (buyerContactDetails.isNotEmpty)
                        Text(
                          buyerContactDetails,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                                color: Theme.of(context).colorScheme.onSurfaceVariant,
                              ),
                        ),
                    ],
                  ),
                ),
              ),
            ],
          ],
          ),
        );

        if (constraints.maxWidth >= 1180) {
          return Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(flex: 3, child: left),
              const SizedBox(width: 16),
              Expanded(flex: 2, child: actions),
            ],
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [left, const SizedBox(height: 8), actions],
        );
      },
    );
  }

}

class _StepScroller extends StatelessWidget {
  const _StepScroller({
    required this.selectedIndex,
    required this.steps,
    required this.disabledStepKeys,
    required this.draft,
    required this.onSelect,
  });

  final int selectedIndex;
  final List<_StepDefinition> steps;
  final Set<String> disabledStepKeys;
  final CalculatorDraft draft;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context) {
    return ListView.separated(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: 4),
      itemBuilder: (context, index) {
        final step = steps[index];
        final disabled = disabledStepKeys.contains(step.key);
        final complete = !disabled && _isStepComplete(step.key, draft);
        final selected = index == selectedIndex;
        return _StepNavTab(
          step: step,
          selected: selected,
          disabled: disabled,
          complete: complete,
          onTap: disabled ? null : () => onSelect(index),
        );
      },
      separatorBuilder: (_, __) => const SizedBox(width: 4),
      itemCount: steps.length,
    );
  }
}

class _StepNavTab extends StatelessWidget {
  const _StepNavTab({
    required this.step,
    required this.selected,
    required this.disabled,
    required this.complete,
    required this.onTap,
  });

  final _StepDefinition step;
  final bool selected;
  final bool disabled;
  final bool complete;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final backgroundColor = disabled
        ? colorScheme.surfaceContainerHighest.withValues(alpha: 0.42)
        : selected
            ? colorScheme.primaryContainer.withValues(alpha: 0.72)
            : colorScheme.surfaceContainerHighest.withValues(alpha: 0.58);
    final borderColor = selected
        ? colorScheme.primary.withValues(alpha: 0.68)
        : colorScheme.outlineVariant.withValues(alpha: disabled ? 0.35 : 0.78);
    final iconColor = disabled
        ? colorScheme.onSurfaceVariant.withValues(alpha: 0.45)
        : selected
            ? colorScheme.primary
            : colorScheme.onSurfaceVariant;
    final tooltip = disabled
        ? '${step.title}\nNot configured for selected template'
        : step.title;

    return Tooltip(
      message: tooltip,
      waitDuration: const Duration(milliseconds: 350),
      child: SizedBox(
        width: complete ? 52 : 42,
        height: 40,
        child: Stack(
          fit: StackFit.expand,
          children: [
            ClipPath(
              clipper: const _StepNavTabClipper(),
              child: Material(
                color: backgroundColor,
                child: InkWell(
                  onTap: onTap,
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            disabled ? Icons.lock_outline : step.icon,
                            size: 18,
                            color: iconColor,
                          ),
                          if (complete) ...[
                            const SizedBox(width: 3),
                            Icon(
                              Icons.check,
                              size: 13,
                              color: disabled
                                  ? colorScheme.onSurfaceVariant.withValues(alpha: 0.45)
                                  : colorScheme.primary,
                            ),
                          ],
                        ],
                      ),
                      if (selected)
                        Positioned(
                          left: 7,
                          right: 13,
                          bottom: 4,
                          child: Container(
                            height: 2,
                            color: colorScheme.primary,
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
            IgnorePointer(
              child: CustomPaint(
                painter: _StepNavTabBorderPainter(
                  color: borderColor,
                  selected: selected,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _StepNavTabBorderPainter extends CustomPainter {
  const _StepNavTabBorderPainter({
    required this.color,
    required this.selected,
  });

  final Color color;
  final bool selected;

  @override
  void paint(Canvas canvas, Size size) {
    final path = const _StepNavTabClipper().getClip(size);
    final borderPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = selected ? 1.2 : 0.8
      ..color = color;
    canvas.drawPath(path, borderPaint);
  }

  @override
  bool shouldRepaint(covariant _StepNavTabBorderPainter oldDelegate) {
    return oldDelegate.color != color || oldDelegate.selected != selected;
  }
}

class _StepNavTabClipper extends CustomClipper<Path> {
  const _StepNavTabClipper();

  @override
  Path getClip(Size size) {
    final nose = (size.height * 0.28).clamp(8.0, 12.0).toDouble();
    return Path()
      ..moveTo(0, 0)
      ..lineTo(size.width - nose, 0)
      ..lineTo(size.width, size.height / 2)
      ..lineTo(size.width - nose, size.height)
      ..lineTo(0, size.height)
      ..close();
  }

  @override
  bool shouldReclip(covariant _StepNavTabClipper oldClipper) => false;
}


class _StepCard extends ConsumerWidget {
  const _StepCard({
    required this.selectedStep,
    required this.steps,
    required this.calculatorContext,
    required this.draft,
    required this.selectedTemplate,
    required this.onNext,
    required this.onBack,
    required this.canAdvance,
    required this.onAdvanceBlocked,
    required this.onCalculate,
    required this.onModelChanged,
    required this.canCalculate,
    required this.roofModelState,
    required this.isLoadedCalculation,
    required this.onModuleFocusChanged,
    required this.onGlassFieldFocusChanged,
    required this.onManufacturingFieldFocusChanged,
    required this.onPostsDialogClosed,
  });

  final int selectedStep;
  final List<_StepDefinition> steps;
  final CalculatorContext calculatorContext;
  final CalculatorDraft draft;
  final CalculatorTemplateOption? selectedTemplate;
  final VoidCallback onNext;
  final VoidCallback onBack;
  final bool canAdvance;
  final VoidCallback onAdvanceBlocked;
  final Future<void> Function({String? successMessage}) onCalculate;
  final ValueChanged<String?> onModelChanged;
  final bool canCalculate;
  final _RoofModelStepState roofModelState;
  final bool isLoadedCalculation;
  final ValueChanged<int?> onModuleFocusChanged;
  final ValueChanged<int?> onGlassFieldFocusChanged;
  final void Function(String? kind, int? fieldIndex) onManufacturingFieldFocusChanged;
  final VoidCallback onPostsDialogClosed;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final step = steps[selectedStep];
    final result = ref.watch(calculatorResultProvider).asData?.value;
    final setContentsPreview = step.key == 'set_contents'
        ? ref.watch(calculatorSetContentsProvider).asData?.value
        : null;
    final warningMessages = _calculatorWarningMessagesByStep(
      draft: draft,
      result: result,
      setContentsPreview: setContentsPreview,
      catalogWarnings: calculatorContext.loadedCatalogWarnings,
      standardColorCodes: (calculatorContext.references['colors'] ?? const [])
          .map((option) => option.code),
    )[step.key] ?? const [];
    final attentionMessages = _calculatorAttentionMessagesByStep(
      draft: draft,
      result: result,
      setContentsPreview: setContentsPreview,
      selectedTemplate: selectedTemplate,
      calculatorContext: calculatorContext,
    )[step.key] ?? const [];
    return Card(
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 18, 20, 12),
            child: Row(
              children: [
                Icon(step.icon, color: Theme.of(context).colorScheme.primary),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    step.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                ),
                if (attentionMessages.isNotEmpty) ...[
                  const SizedBox(width: 12),
                  _AttentionDropdown(messages: attentionMessages),
                ],
                if (warningMessages.isNotEmpty) ...[
                  const SizedBox(width: 12),
                  _WarningsDropdown(messages: warningMessages),
                ],
                if (attentionMessages.isNotEmpty || warningMessages.isNotEmpty)
                  const SizedBox(width: 12),
                Text('${selectedStep + 1}/${steps.length}', style: Theme.of(context).textTheme.labelLarge),
              ],
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: ColoredBox(
              color: Theme.of(context).colorScheme.surface,
              child: _buildStepFrame(context, ref, step.key),
            ),
          ),
          const Divider(height: 1),
          Padding(
            padding: const EdgeInsets.all(12),
            child: Row(
              children: [
                OutlinedButton.icon(
                  onPressed: selectedStep == 0 ? null : onBack,
                  icon: const Icon(Icons.chevron_left),
                  label: const Text('Back'),
                ),
                const SizedBox(width: 8),
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: selectedStep == steps.length - 1 || canAdvance
                      ? null
                      : onAdvanceBlocked,
                  child: OutlinedButton.icon(
                    onPressed: selectedStep == steps.length - 1 || !canAdvance
                        ? null
                        : onNext,
                    icon: const Icon(Icons.chevron_right),
                    label: const Text('Next'),
                  ),
                ),
                const Spacer(),
                FilledButton.icon(
                  onPressed: canCalculate ? () => onCalculate() : null,
                  icon: const Icon(Icons.play_arrow_rounded),
                  label: const Text('Calculate'),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }


  Future<void> _confirmAndReloadSetContents(
    BuildContext context,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Update set contents?'),
        content: const DialogMessage(
          'Calculated segments will be rebuilt from the current roof geometry. Only real manual changes, excluded segments, manual components and derived-accessory overrides are reapplied by their stable segment IDs. The full server calculation will then run automatically.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Recalculate'),
          ),
        ],
      ),
    );

    if (confirmed != true) return;

    try {
      await onCalculate(
        successMessage: 'Set contents updated; server data recalculated and loaded.',
      );
    } catch (error) {
      if (!context.mounted) return;
      showTopNotification(
        context,
        'Set contents update failed: $error',
        type: TopNotificationType.error,
      );
    }
  }

  Widget _buildStepFrame(BuildContext context, WidgetRef ref, String key) {
    if (key == 'set_contents' || key == 'accessory') {
      return Padding(
        padding: const EdgeInsets.all(20),
        child: _buildStep(context, ref, key),
      );
    }

    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: _buildStep(context, ref, key),
    );
  }

  Widget _buildStep(BuildContext context, WidgetRef ref, String key) {
    final notifier = ref.read(calculatorDraftProvider.notifier);
    switch (key) {
      case 'product':
        return _ProductStep(
          contextData: calculatorContext,
          draft: draft,
          isLoadedCalculation: isLoadedCalculation,
          mediaRepository: ref.read(resourceRepositoryProvider),
          onOrganizationChanged: notifier.setOrganization,
          onProductFamilyChanged: notifier.setProductFamily,
          onPriceModeChanged: notifier.setPriceMode,
          onQuoteNoExternalChanged: notifier.setQuoteNoExternal,
          onSubmissionDateChanged: notifier.setSubmissionDate,
          onExternalNotesChanged: notifier.setExternalNotes,
          onRelatedCustomerChanged: notifier.setRelatedCustomer,
          onBrandingChanged: notifier.setBranding,
          onEngravingEnabledChanged: notifier.setEngravingEnabled,
          onOpenOrganization: (organizationId) => ref
              .read(selectedResourceProvider.notifier)
              .select('organizations', filters: {'id': organizationId}),
        );
      case 'template':
        return _TemplateStep(
          contextData: calculatorContext,
          draft: draft,
          selectedTemplate: selectedTemplate,
          onTemplateChanged: notifier.setTemplate,
        );
      case 'model':
        return _ModelStep(
          roofModelState: roofModelState,
          draft: draft,
          mediaRepository: ref.read(resourceRepositoryProvider),
          onChanged: onModelChanged,
          onWallMountedChanged: notifier.setWallMounted,
          onCoveringEnabledChanged: notifier.setCoveringEnabled,
          onMarkiseEnabledChanged: notifier.setMarkiseEnabled,
        );
      case 'dimensions':
        return _DimensionsStep(
          draft: draft,
          notifier: notifier,
          selectedRoofModel: roofModelState.selectedForCode(draft.modelCode),
          selectedTemplate: selectedTemplate,
          isLoadedCalculation: isLoadedCalculation,
          onModuleFocusChanged: onModuleFocusChanged,
        );
      case 'covering':
        return _CoveringStep(
          draft: draft,
          selectedTemplate: selectedTemplate,
          selectedRoofModel: roofModelState.selectedForCode(draft.modelCode),
          notifier: notifier,
          options: calculatorContext.references['tds_glass_covering'] ?? const [],
          onCoveringEnabledChanged: notifier.setCoveringEnabled,
          onMarkiseEnabledChanged: notifier.setMarkiseEnabled,
          isLoadedCalculation: isLoadedCalculation,
          onModuleFocusChanged: onModuleFocusChanged,
          onGlassFieldFocusChanged: onGlassFieldFocusChanged,
        );
      case 'markise':
        return _MarkiseStep(
          draft: draft,
          selectedTemplate: selectedTemplate,
          selectedRoofModel: roofModelState.selectedForCode(draft.modelCode),
          options: calculatorContext.references['awning_models'] ?? const [],
          result: ref.watch(calculatorResultProvider).asData?.value,
          notifier: notifier,
          onModuleFocusChanged: onModuleFocusChanged,
        );
      case 'color':
        return _ColorStep(
          contextData: calculatorContext,
          draft: draft,
          notifier: notifier,
        );
      case 'set_contents':
        final preview = ref.watch(calculatorSetContentsProvider);
        final result = ref.watch(calculatorResultProvider).maybeWhen(
              data: (value) => value,
              orElse: () => null,
            );
        return _SetContentsStep(
          contextData: calculatorContext,
          draft: draft,
          selectedTemplate: selectedTemplate,
          notifier: notifier,
          preview: preview,
          isLoadedCalculation: isLoadedCalculation,
          diagnostics: result?.manualComponentDiagnostics ?? const [],
          mediaRepository: ref.read(resourceRepositoryProvider),
          weights: result?.weights ?? const {},
          result: result,
          // Posts as the previews place them, from the current draft (the dialog reads it again after each choice).
          postPlan: () {
            final current = ref.read(calculatorDraftProvider);
            final previewData = _geometryPreviewRenderDataFor(
              draft: current,
              calculatorContext: calculatorContext,
              roofModelState: roofModelState,
              result: ref.read(calculatorResultProvider).asData?.value,
            );
            return geometryPreviewPostPlan(
              modelCode: current.modelCode,
              modelLabel: previewData.selectedModel?.label,
              geometryParams: geometryPreviewParamsFromDraft(current),
              modules: current.setContents,
              calculatedModules: previewData.roofCalculation.modules,
              wallMounted: current.wallMounted,
              postCount: previewData.postCount,
              roofParameters: selectedTemplate?.roofParameters ?? const {},
            );
          },
          onPostsDialogClosed: onPostsDialogClosed,
          onModuleFocusChanged: onModuleFocusChanged,
          onManufacturingFieldFocusChanged: onManufacturingFieldFocusChanged,
          onUpdateFromDefaults: () => _confirmAndReloadSetContents(context),
          onOpenRuleSet: (id) => ref
              .read(selectedResourceProvider.notifier)
              .select('rule_sets', filters: {'id': id}),
          onOpenRuleMatrix: (matrixId, ruleSetId) => ref
              .read(selectedResourceProvider.notifier)
              .select(
                'rule_matrices',
                filters: {
                  'id': matrixId,
                  if (ruleSetId != null && ruleSetId.isNotEmpty) 'rule_set_id': ruleSetId,
                },
              ),
        );
      case 'accessory':
        final result = ref.watch(calculatorResultProvider).maybeWhen(
              data: (value) => value,
              orElse: () => null,
            );
        final accessoryPreview = ref.watch(calculatorSetContentsProvider).asData?.value;
        return _AccessoryStep(
          contextData: calculatorContext,
          draft: draft,
          notifier: notifier,
          derivedAccessories: result?.derivedAccessories ?? accessoryPreview?.derivedAccessories ?? const [],
          derivedDiagnostics: result?.derivedAccessoryDiagnostics ?? const [],
          manualDiagnostics: result?.manualComponentDiagnostics ?? const [],
          mediaRepository: ref.read(resourceRepositoryProvider),
          weights: result?.weights ?? const {},
          onFastenersPressed: () {
            showTopNotification(
              context,
              'Fasteners import will be connected in the next iteration.',
            );
          },
        );
      case 'options':
        final result = ref.watch(calculatorResultProvider).maybeWhen(
              data: (value) => value,
              orElse: () => null,
            );
        return _OptionsStep(
          contextData: calculatorContext,
          draft: draft,
          notifier: notifier,
          optionDiagnostics: result?.optionDiagnostics ?? const [],
          mediaRepository: ref.read(resourceRepositoryProvider),
          weights: result?.weights ?? const {},
        );
      case 'delivery':
        return _DeliveryStep(
          draft: draft,
          options: calculatorContext.references['handover_types'] ?? const [],
          standardColorOptions: calculatorContext.references['colors'] ?? const [],
          leadTimeOptions:
              calculatorContext.references['delivery_lead_times'] ?? const [],
          useTdsGlassRules:
              selectedTemplate?.productFamilyCode.toLowerCase() == 'tds',
          onHandoverChanged: notifier.setHandover,
          onCompletionWeekChanged: notifier.setCompletionWeek,
          onDeliveryLatestChanged: notifier.setDeliveryLatest,
        );
      case 'summary':
      default:
        return _SummaryStep(
          draft: draft,
          selectedTemplate: selectedTemplate,
          selectedRoofModel: roofModelState.selectedForCode(draft.modelCode),
          coveringName: _coveringDisplayName(
            calculatorContext.references['tds_glass_covering'] ?? const [],
            draft.coveringCode,
          ),
        );
    }
  }
}

class _ProductStep extends StatefulWidget {
  const _ProductStep({
    required this.contextData,
    required this.draft,
    required this.isLoadedCalculation,
    required this.mediaRepository,
    required this.onOrganizationChanged,
    required this.onProductFamilyChanged,
    required this.onPriceModeChanged,
    required this.onQuoteNoExternalChanged,
    required this.onSubmissionDateChanged,
    required this.onExternalNotesChanged,
    required this.onRelatedCustomerChanged,
    required this.onBrandingChanged,
    required this.onEngravingEnabledChanged,
    required this.onOpenOrganization,
  });

  final CalculatorContext contextData;
  final CalculatorDraft draft;
  final bool isLoadedCalculation;
  final AdminResourceRepository mediaRepository;
  final ValueChanged<String?> onOrganizationChanged;
  final ValueChanged<String?> onProductFamilyChanged;
  final ValueChanged<String?> onPriceModeChanged;
  final ValueChanged<String> onQuoteNoExternalChanged;
  final ValueChanged<String?> onSubmissionDateChanged;
  final ValueChanged<String> onExternalNotesChanged;
  final ValueChanged<String?> onRelatedCustomerChanged;
  final ValueChanged<Map<String, dynamic>> onBrandingChanged;
  final ValueChanged<bool> onEngravingEnabledChanged;
  final ValueChanged<String> onOpenOrganization;

  @override
  State<_ProductStep> createState() => _ProductStepState();
}

class _ProductStepState extends State<_ProductStep> {
  late final TextEditingController _quoteNoExternal;
  late final TextEditingController _submissionDate;
  late final TextEditingController _externalNotes;
  late final TextEditingController _organizationSearch;
  late final FocusNode _organizationFocus;
  late final TextEditingController _relatedCustomerSearch;
  late final FocusNode _relatedCustomerFocus;
  bool _byRelatedCustomer = false;
  String? _selectedRelatedCustomerId;

  @override
  void initState() {
    super.initState();
    _quoteNoExternal = TextEditingController(text: widget.draft.quoteNoExternal ?? '');
    _submissionDate = TextEditingController(text: widget.draft.submissionDate ?? '');
    _externalNotes = TextEditingController(text: widget.draft.externalNotes ?? '');
    _organizationSearch = TextEditingController(text: _organizationLabel(widget.draft.organizationId) ?? '');
    _organizationFocus = FocusNode();
    _relatedCustomerSearch = TextEditingController();
    _relatedCustomerFocus = FocusNode();
    _byRelatedCustomer = _brandingSourceCode(widget.draft.branding) == 'selected_organization' ||
        (widget.draft.relatedCustomerId ?? '').isNotEmpty;
    _selectedRelatedCustomerId = widget.draft.relatedCustomerId;
    _scheduleBrandingSync();
  }

  @override
  void didUpdateWidget(covariant _ProductStep oldWidget) {
    super.didUpdateWidget(oldWidget);
    _sync(_quoteNoExternal, widget.draft.quoteNoExternal);
    _sync(_submissionDate, widget.draft.submissionDate);
    _sync(_externalNotes, widget.draft.externalNotes);
    if (oldWidget.draft.organizationId != widget.draft.organizationId) {
      _sync(_organizationSearch, _organizationLabel(widget.draft.organizationId));
      _byRelatedCustomer = false;
      _selectedRelatedCustomerId = null;
      _relatedCustomerSearch.clear();
    }
    if (oldWidget.draft.relatedCustomerId != widget.draft.relatedCustomerId &&
        widget.draft.relatedCustomerId != _selectedRelatedCustomerId) {
      _selectedRelatedCustomerId = widget.draft.relatedCustomerId;
    }
    _scheduleBrandingSync();
  }

  void _sync(TextEditingController controller, String? value) {
    final text = value ?? '';
    if (controller.text != text) controller.text = text;
  }

  void _scheduleBrandingSync() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || widget.isLoadedCalculation) return;
      final relatedCustomers = widget.contextData.relatedCustomersFor(widget.draft.organizationId);
      final canUseRelatedCustomer = relatedCustomers.isNotEmpty;
      final shouldUseRelatedBranding = _byRelatedCustomer && canUseRelatedCustomer;
      if (_byRelatedCustomer && !canUseRelatedCustomer) {
        setState(() {
          _byRelatedCustomer = false;
          _selectedRelatedCustomerId = null;
        });
        widget.onRelatedCustomerChanged(null);
      }
      _applyBranding(byRelatedCustomer: shouldUseRelatedBranding);
    });
  }

  String _brandingSourceCode(Map<String, dynamic> branding) {
    final value = branding['source_code'] ?? branding['sourceCode'];
    return value == null ? '' : '$value'.trim();
  }

  bool _brandingEngravingEnabled() {
    final value = widget.draft.branding['engraving_enabled'] ?? widget.draft.branding['engravingEnabled'];
    if (value is bool) return value;
    if (value is num) return value != 0;
    if (value is String) {
      return ['true', '1', 'yes', 'y'].contains(value.trim().toLowerCase());
    }
    return false;
  }

  CalculatorOption? _organizationById(String? organizationId) {
    final id = organizationId?.trim() ?? '';
    if (id.isEmpty) return null;
    return widget.contextData.organizations.where((entry) => entry.id == id).firstOrNull;
  }

  // Organization field text: "Name - Kundennummer".
  String? _organizationLabel(String? organizationId) {
    final option = _organizationById(organizationId);
    return option == null ? null : _calculatorPartyShortCustomerLabel(option);
  }

  CalculatorBranding? _brandingFromOrganization(CalculatorOption? organization) {
    if (organization == null) return null;
    final branding = CalculatorBranding.fromJson(organization.raw);
    return branding.hasLogo || (branding.engravingText ?? '').isNotEmpty ? branding : null;
  }

  CalculatorBranding? _engravingBranding(bool byRelatedCustomer) {
    if (byRelatedCustomer) {
      final relatedCustomers = widget.contextData.relatedCustomersFor(widget.draft.organizationId);
      return _brandingFromOrganization(_selectedRelatedCustomer(relatedCustomers));
    }
    return _brandingFromOrganization(_organizationById(widget.draft.organizationId));
  }

  Map<String, dynamic> _brandingJsonFor({
    required bool byRelatedCustomer,
    bool? engravingEnabled,
  }) {
    final baseBranding = widget.contextData.headBranding;
    final next = baseBranding?.toCalculationJson(
          sourceCode: 'head_company',
          engravingEnabled: false,
        ) ??
        <String, dynamic>{
          'source_code': 'head_company',
          'engraving_enabled': false,
        };

    final engravingBranding = _engravingBranding(byRelatedCustomer);
    final engravingText = engravingBranding?.engravingText?.trim() ?? '';
    if (engravingText.isEmpty) return next;

    next['engraving_text'] = engravingText;
    next['engraving_enabled'] = engravingEnabled ?? _brandingEngravingEnabled();
    final engravingOrganizationId = engravingBranding?.organizationId?.trim() ?? '';
    if (engravingOrganizationId.isNotEmpty) {
      next['engraving_organization_id'] = engravingOrganizationId;
    }
    next['engraving_source_code'] = byRelatedCustomer ? 'related_customer' : 'own_organization';
    if (byRelatedCustomer) {
      final selected = _selectedRelatedCustomer(
        widget.contextData.relatedCustomersFor(widget.draft.organizationId),
      );
      if (selected != null) next['engraving_relation_id'] = selected.id;
    }
    return next;
  }

  void _applyBranding({required bool byRelatedCustomer, bool? engravingEnabled}) {
    final next = _brandingJsonFor(
      byRelatedCustomer: byRelatedCustomer,
      engravingEnabled: engravingEnabled,
    );
    if (_sameStringMap(widget.draft.branding, next)) return;
    widget.onBrandingChanged(next);
  }

  bool _sameStringMap(Map<String, dynamic> a, Map<String, dynamic> b) {
    if (a.length != b.length) return false;
    for (final key in {...a.keys, ...b.keys}) {
      if ('${a[key] ?? ''}' != '${b[key] ?? ''}') return false;
    }
    return true;
  }

  CalculatorBranding? _activeEngravingBranding(bool canUseRelatedCustomer) {
    return _engravingBranding(_byRelatedCustomer && canUseRelatedCustomer);
  }

  @override
  void dispose() {
    _quoteNoExternal.dispose();
    _submissionDate.dispose();
    _externalNotes.dispose();
    _organizationSearch.dispose();
    _organizationFocus.dispose();
    _relatedCustomerSearch.dispose();
    _relatedCustomerFocus.dispose();
    super.dispose();
  }

  Future<void> _pickSubmissionDate() async {
    final current = DateTime.tryParse(widget.draft.submissionDate ?? '');
    final picked = await showDatePicker(
      context: context,
      initialDate: current ?? DateTime.now(),
      firstDate: DateTime(1, 1, 1),
      lastDate: DateTime(9999, 12, 31),
    );
    if (picked == null || !mounted) return;
    final value = DateFormat('yyyy-MM-dd').format(picked);
    _submissionDate.text = value;
    widget.onSubmissionDateChanged(value);
  }

  String _relatedCustomerName(CalculatorOption option) {
    final rawName = option.raw['short_name'] ?? option.raw['display_name'] ?? option.raw['legal_name'];
    final value = rawName == null ? '' : '$rawName'.trim();
    return value.isNotEmpty ? value : option.label;
  }

  CalculatorOption? _selectedRelatedCustomer(List<CalculatorOption> relatedCustomers) {
    for (final option in relatedCustomers) {
      if (option.id == _selectedRelatedCustomerId) return option;
    }
    final currentName = widget.draft.quoteNoExternal?.trim() ?? '';
    if (currentName.isNotEmpty) {
      for (final option in relatedCustomers) {
        if (_relatedCustomerName(option) == currentName) return option;
      }
    }
    return null;
  }

  void _setByRelatedCustomer(bool value, List<CalculatorOption> relatedCustomers) {
    if (!value) {
      setState(() {
        _byRelatedCustomer = false;
        _selectedRelatedCustomerId = null;
      });
      _relatedCustomerSearch.clear();
      widget.onRelatedCustomerChanged(null);
      _applyBranding(byRelatedCustomer: false, engravingEnabled: false);
      return;
    }

    if (relatedCustomers.isEmpty) return;
    final selected = _selectedRelatedCustomer(relatedCustomers) ?? relatedCustomers.first;
    setState(() {
      _byRelatedCustomer = true;
      _selectedRelatedCustomerId = selected.id;
    });
    _relatedCustomerSearch.text = _relatedCustomerName(selected);
    widget.onRelatedCustomerChanged(selected.id);
    widget.onQuoteNoExternalChanged(_relatedCustomerName(selected));
    _applyBranding(byRelatedCustomer: true);
  }

  void _selectOrganization(CalculatorOption option) {
    final label = _calculatorPartyShortCustomerLabel(option);
    setState(() {
      _organizationSearch.value = TextEditingValue(
        text: label,
        selection: TextSelection.collapsed(offset: label.length),
      );
      _byRelatedCustomer = false;
      _selectedRelatedCustomerId = null;
    });
    _organizationFocus.unfocus();
    _relatedCustomerSearch.clear();
    widget.onOrganizationChanged(option.id);
    widget.onRelatedCustomerChanged(null);

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || widget.draft.organizationId != option.id) return;
      _sync(_organizationSearch, label);
      _applyBranding(byRelatedCustomer: false, engravingEnabled: false);
    });
  }

  String? _buyerOrganizationId(CalculatorOption? relatedCustomer) {
    if (_byRelatedCustomer && relatedCustomer != null) {
      final raw = relatedCustomer.raw;
      for (final key in const ['child_organization_id', 'organization_id', 'branding_organization_id']) {
        final value = raw[key]?.toString().trim() ?? '';
        if (value.isNotEmpty) return value;
      }
    }
    final organizationId = widget.draft.organizationId?.trim() ?? '';
    return organizationId.isEmpty ? null : organizationId;
  }

  CalculatorBuyerContact _contactForOption(CalculatorOption? option) {
    if (option == null) return const CalculatorBuyerContact();
    final raw = option.raw;
    String? text(Object? value) {
      final normalized = value == null ? '' : '$value'.trim();
      return normalized.isEmpty ? null : normalized;
    }

    return CalculatorBuyerContact(
      customerNumber: text(raw['customer_number']),
      organizationName:
          text(raw['legal_name']) ?? text(raw['display_name']) ?? option.label,
      contactName: text(raw['configurator_contact_full_name']),
      email: text(raw['configurator_contact_email']),
      phone: text(raw['configurator_contact_phone']),
    );
  }

  @override
  Widget build(BuildContext context) {
    final relatedCustomers = widget.contextData.relatedCustomersFor(widget.draft.organizationId);
    final canUseRelatedCustomer = relatedCustomers.isNotEmpty;
    final selectedRelatedCustomer = _selectedRelatedCustomer(relatedCustomers);
    if (!_relatedCustomerFocus.hasFocus) {
      _sync(_relatedCustomerSearch, selectedRelatedCustomer == null ? null : _relatedCustomerName(selectedRelatedCustomer));
    }
    final engravingBranding = _activeEngravingBranding(canUseRelatedCustomer);
    final engravingText = engravingBranding?.engravingText?.trim() ?? '';
    final engravingEnabled = _brandingEngravingEnabled();
    final parentOrganization = _organizationById(widget.draft.organizationId);
    final parentContact = _contactForOption(parentOrganization);
    final b2bMode =
        _byRelatedCustomer && canUseRelatedCustomer && selectedRelatedCustomer != null;
    final b2bContact =
        b2bMode ? _contactForOption(selectedRelatedCustomer) : const CalculatorBuyerContact();
    final b2bOrganizationId =
        b2bMode ? _buyerOrganizationId(selectedRelatedCustomer) : null;
    final logoBranding = b2bMode
        ? _brandingFromOrganization(parentOrganization)
        : widget.contextData.headBranding;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Calculation context', style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 8),
        Text(
          'Internal users may choose organization and price mode. Customer API must derive these values from the authenticated session.',
          style: Theme.of(context).textTheme.bodyMedium,
        ),
        const SizedBox(height: 20),
        _SearchableOptionField<CalculatorOption>(
          label: 'Organization',
          controller: _organizationSearch,
          focusNode: _organizationFocus,
          options: widget.contextData.organizations,
          displayStringForOption: _calculatorPartyShortCustomerLabel,
          searchStringForOption: (option) => [
            option.label,
            option.raw['customer_number'],
            option.code,
            option.raw['legal_name'],
            option.raw['display_name'],
            option.raw['short_name'],
          ].whereType<Object>().join(' '),
          onSelected: _selectOrganization,
        ),
        if (parentContact.hasOrganization || parentContact.hasContact) ...[
          const SizedBox(height: 8),
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: _OrganizationLinkPlaque(
                    roleLabel: b2bMode ? 'Parent dealer' : 'Organization',
                    contact: parentContact,
                    onTap: (widget.draft.organizationId?.trim() ?? '').isEmpty
                        ? null
                        : () => widget.onOpenOrganization(widget.draft.organizationId!),
                  ),
                ),
                CustomerSyncStatusButton(organizationId: widget.draft.organizationId),
              ],
            ),
          ),
        ],
        if (b2bMode &&
            (b2bContact.hasOrganization || b2bContact.hasContact)) ...[
          const SizedBox(height: 8),
          _OrganizationLinkPlaque(
            roleLabel: 'B2B partner',
            contact: b2bContact,
            onTap: (b2bOrganizationId ?? '').isEmpty
                ? null
                : () => widget.onOpenOrganization(b2bOrganizationId!),
          ),
        ],
        const SizedBox(height: 16),

        _DropdownField(
          label: 'Product family',
          value: widget.draft.productFamilyId,
          options: widget.contextData.productFamilies,
          idSelector: (option) => option.id,
          onChanged: widget.onProductFamilyChanged,
          emptyLabel: '— All templates —',
        ),
        const SizedBox(height: 16),
        _DropdownField(
          label: 'Price mode',
          value: widget.draft.priceMode,
          options: widget.draft.isEinzelteile ? widget.contextData.priceModes.where((option) => const {'sales', 'dealer_sales', 'retail_sales', 'discounted_sales'}.contains(option.code)).toList() : widget.contextData.priceModes,
          idSelector: (option) => option.code,
          onChanged: widget.onPriceModeChanged,
          emptyLabel: null,
        ),
        const SizedBox(height: 24),
        Row(
          children: [
            Text('Customer fields', style: Theme.of(context).textTheme.titleMedium),
            const Spacer(),
            Text('By Related Customer', style: Theme.of(context).textTheme.bodyMedium),
            Switch(
              value: _byRelatedCustomer && canUseRelatedCustomer,
              onChanged: canUseRelatedCustomer ? (value) => _setByRelatedCustomer(value, relatedCustomers) : null,
            ),
          ],
        ),
        const SizedBox(height: 12),
        if (_byRelatedCustomer && canUseRelatedCustomer)
          _SearchableOptionField<CalculatorOption>(
            label: 'Kommission name *',
            hintText: 'Search related customer',
            controller: _relatedCustomerSearch,
            focusNode: _relatedCustomerFocus,
            options: relatedCustomers,
            displayStringForOption: _relatedCustomerName,
            searchStringForOption: (option) => [
              _relatedCustomerName(option),
              option.label,
              option.code,
              option.raw['legal_name'],
              option.raw['display_name'],
              option.raw['short_name'],
            ].whereType<Object>().join(' '),
            onSelected: (selected) {
              setState(() => _selectedRelatedCustomerId = selected.id);
              widget.onRelatedCustomerChanged(selected.id);
              widget.onQuoteNoExternalChanged(_relatedCustomerName(selected));
              _applyBranding(byRelatedCustomer: true);
            },
          )
        else
          TextField(
            controller: _quoteNoExternal,
            decoration: const InputDecoration(
              labelText: 'Kommission name *',
              helperText: 'Customer-side calculation name / external quote number. Required.',
              border: OutlineInputBorder(),
              isDense: true,
            ),
            onChanged: widget.onQuoteNoExternalChanged,
          ),
        const SizedBox(height: 16),
        TextField(
          controller: _submissionDate,
          readOnly: true,
          onTap: _pickSubmissionDate,
          decoration: InputDecoration(
            labelText: 'Submission date / Eingangsdatum',
            helperText: 'Date when the request was received.',
            border: const OutlineInputBorder(),
            isDense: true,
            suffixIcon: IconButton(
              tooltip: 'Choose date',
              onPressed: _pickSubmissionDate,
              icon: const Icon(Icons.calendar_month_outlined),
            ),
          ),
        ),
        const SizedBox(height: 16),
        IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(
                width: 104,
                child: _BrandingLogoPlaque(
                  branding: logoBranding,
                  repository: widget.mediaRepository,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: TextField(
                  controller: _externalNotes,
                  minLines: 3,
                  maxLines: 5,
                  decoration: const InputDecoration(
                    labelText: 'Quote notes',
                    helperText: 'Customer-side notes for this quote.',
                    border: OutlineInputBorder(),
                    alignLabelWithHint: true,
                  ),
                  onChanged: widget.onExternalNotesChanged,
                ),
              ),
            ],
          ),
        ),
        if (engravingText.isNotEmpty) ...[
          const SizedBox(height: 16),
          _EngravingTextToggle(
            text: engravingText,
            enabled: engravingEnabled,
            onChanged: (value) {
              widget.onEngravingEnabledChanged(value);
              _applyBranding(
                byRelatedCustomer: _byRelatedCustomer && canUseRelatedCustomer,
                engravingEnabled: value,
              );
            },
          ),
        ],
      ],
    );
  }
}


class _OrganizationLinkPlaque extends StatelessWidget {
  const _OrganizationLinkPlaque({
    required this.roleLabel,
    required this.contact,
    required this.onTap,
  });

  final String roleLabel;
  final CalculatorBuyerContact contact;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final details = [
      contact.customerNumber == null ? null : 'Kdnr. ${contact.customerNumber}',
      contact.contactName,
      contact.email,
      contact.phone,
    ]
        .whereType<String>()
        .where((value) => value.trim().isNotEmpty)
        .join(' · ');

    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
          child: Row(
            children: [
              SizedBox(
                width: 96,
                child: Text(
                  roleLabel,
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                        fontWeight: FontWeight.w700,
                      ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (contact.hasOrganization)
                      Text(
                        contact.organizationName!,
                        style: Theme.of(context).textTheme.labelLarge,
                      ),
                    if (details.isNotEmpty) ...[
                      const SizedBox(height: 3),
                      Text(
                        details,
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                  ],
                ),
              ),
              if (onTap != null) ...[
                const SizedBox(width: 8),
                const Icon(Icons.open_in_new, size: 18),
              ],
            ],
          ),
        ),
      ),
    );
  }
}


class _BrandingLogoPlaque extends StatelessWidget {
  const _BrandingLogoPlaque({
    required this.branding,
    required this.repository,
  });

  final CalculatorBranding? branding;
  final AdminResourceRepository repository;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final logoFileId = branding?.logoFileId?.trim() ?? '';
    final label = branding == null ? 'Logo —' : 'Logo ${branding!.shortLabel}';

    return InputDecorator(
      decoration: InputDecoration(
        labelText: label,
        border: const OutlineInputBorder(),
        contentPadding: const EdgeInsets.all(6),
      ),
      child: Center(
        child: logoFileId.isEmpty
            ? Icon(Icons.image_not_supported_outlined, color: colorScheme.onSurfaceVariant)
            : FutureBuilder<ApiBinaryResponse>(
                future: _catalogMediaFuture(repository, logoFileId),
                builder: (context, snapshot) {
                  if (snapshot.connectionState == ConnectionState.waiting) {
                    return const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    );
                  }
                  final response = snapshot.data;
                  if (snapshot.hasError || response == null || response.bytes.isEmpty) {
                    return Icon(Icons.broken_image_outlined, color: colorScheme.onSurfaceVariant);
                  }
                  return Padding(
                    padding: const EdgeInsets.all(2),
                    child: FittedBox(
                      fit: BoxFit.contain,
                      child: Image.memory(
                        response.bytes,
                        errorBuilder: (_, __, ___) => Icon(Icons.broken_image_outlined, color: colorScheme.onSurfaceVariant),
                      ),
                    ),
                  );
                },
              ),
      ),
    );
  }
}

class _EngravingTextToggle extends StatelessWidget {
  const _EngravingTextToggle({
    required this.text,
    required this.enabled,
    required this.onChanged,
  });

  final String text;
  final bool enabled;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final theme = Theme.of(context);
    final engravingText = text.trim();
    final hasText = engravingText.isNotEmpty;
    final active = enabled && hasText;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        border: Border.all(color: colorScheme.outlineVariant),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          Switch(
            value: active,
            onChanged: hasText ? onChanged : null,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Opacity(
              opacity: active ? 1 : 0.45,
              child: SelectableText.rich(
                TextSpan(
                  style: theme.textTheme.bodyMedium,
                  children: [
                    TextSpan(
                      text: 'Engraving text: ',
                      style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600),
                    ),
                    TextSpan(text: hasText ? engravingText : '—'),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _EinzelteileConditions extends ConsumerWidget {
  const _EinzelteileConditions({required this.draft});
  final CalculatorDraft draft;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final notifier = ref.read(calculatorDraftProvider.notifier);
    return Padding(padding: const EdgeInsets.symmetric(vertical: 12), child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        DropdownButtonFormField<String>(key: ValueKey(draft.werk), initialValue: draft.werk,
          decoration: const InputDecoration(labelText: 'Werk'),
          items: [for (final value in const ['Werk 1', 'Werk 2', 'Werk 3']) DropdownMenuItem(value: value, child: Text(value))],
          onChanged: (value) => notifier.setEinzelteile(werk: value)),
        SwitchListTile(contentPadding: EdgeInsets.zero, title: const Text('Reklamation'),
          subtitle: const Text('Kostenloser Ersatzauftrag; Material und Reserve bleiben erhalten.'),
          value: draft.reclamation, onChanged: (value) => notifier.setEinzelteile(reclamation: value)),
        if (draft.reclamation) TextFormField(initialValue: draft.reclamationReason,
          decoration: InputDecoration(labelText: 'Reklamationsgrund *',
            errorText: (draft.reclamationReason ?? '').trim().isEmpty ? 'Bitte Reklamationsgrund eingeben.' : null),
          maxLines: 2, maxLength: 2000,
          onChanged: (value) => notifier.setEinzelteile(reason: value)),
      ],
    ));
  }
}

class _EinzelteilePreview extends StatelessWidget {
  const _EinzelteilePreview({required this.draft, required this.contextData,
    required this.mediaRepository, required this.template});
  final CalculatorDraft draft;
  final CalculatorContext contextData;
  final AdminResourceRepository mediaRepository;
  final CalculatorTemplateOption? template;

  @override
  Widget build(BuildContext context) {
    return _ScrollableResultCard(child: TemplateGeometryPreview(
      title: template?.name ?? 'Einzelteile',
      mediaRepository: mediaRepository,
      mediaFileId: template?.geometryPreviewImageEnabled == true
          ? template?.geometryPreviewMediaFileId : null,
      details: EinzelteilePreviewDetails(draft: draft, contextData: contextData,
          colorFor: (code) => _colorPreviewDataFor(contextData, code)?.color),
    ));
  }
}

class _TemplateStep extends StatelessWidget {
  const _TemplateStep({
    required this.contextData,
    required this.draft,
    required this.selectedTemplate,
    required this.onTemplateChanged,
  });

  final CalculatorContext contextData;
  final CalculatorDraft draft;
  final CalculatorTemplateOption? selectedTemplate;
  final ValueChanged<String?> onTemplateChanged;

  @override
  Widget build(BuildContext context) {
    final templates = draft.productFamilyId == null
        ? contextData.templates
        : contextData.templates.where((entry) => entry.productFamilyId == draft.productFamilyId).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _TemplateDropdown(
          value: draft.templateId,
          templates: templates,
          onChanged: onTemplateChanged,
        ),
        const SizedBox(height: 20),
        if (selectedTemplate == null)
          const _HintCard(
            icon: Icons.info_outline,
            title: 'Select a published configurator template',
            text: 'The backend will resolve the imported pricing product family, price list and matrix from this template.',
          )
        else ...[
          _TemplateInfoCard(template: selectedTemplate!),
          const SizedBox(height: 16),
        ],
        if (draft.isEinzelteile) ...[
          SizedBox(width: double.infinity, child: Card(margin: EdgeInsets.zero,
            child: Padding(padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('Parameters', style: Theme.of(context).textTheme.labelLarge),
                _EinzelteileConditions(draft: draft),
              ])))),
          const SizedBox(height: 16),
        ],
        if (selectedTemplate != null) _TemplateConstantsCard(template: selectedTemplate!),
      ],
    );
  }
}


class _TemplateConstantsCard extends StatelessWidget {
  const _TemplateConstantsCard({required this.template});

  final CalculatorTemplateOption template;

  @override
  Widget build(BuildContext context) {
    final entries = _templateConstantEntries(template);
    final colorScheme = Theme.of(context).colorScheme;

    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: ExpansionTile(
        initiallyExpanded: false,
        leading: Icon(Icons.data_object_outlined, size: 19, color: colorScheme.primary),
        title: Text('Template calculation parameters', style: Theme.of(context).textTheme.titleSmall),
        subtitle: Text(
          'Effective values from the selected template Parameters module.',
          style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
        ),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('${entries.length}', style: Theme.of(context).textTheme.labelLarge),
            const SizedBox(width: 6),
            const Icon(Icons.expand_more),
          ],
        ),
        childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        children: [
          if (entries.isEmpty)
            Align(
              alignment: Alignment.centerLeft,
              child: Text(
                'No Parameters-module values are configured for this template.',
                style: Theme.of(context).textTheme.bodyMedium,
              ),
            )
          else
            for (var i = 0; i < entries.length; i++) ...[
              _TemplateConstantRow(entry: entries[i]),
              if (i < entries.length - 1) const Divider(height: 18),
            ],
        ],
      ),
    );
  }
}

class _TemplateConstantRow extends StatelessWidget {
  const _TemplateConstantRow({required this.entry});

  final _TemplateConstantEntry entry;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    return LayoutBuilder(
      builder: (context, constraints) {
        final compact = constraints.maxWidth < 680;
        final name = SelectableText(
          entry.path,
          style: theme.textTheme.bodySmall?.copyWith(
            fontFamily: 'monospace',
            fontWeight: FontWeight.w700,
          ),
        );
        final value = SelectableText(
          entry.value,
          style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600),
        );
        final description = Text(
          entry.description,
          style: theme.textTheme.bodySmall?.copyWith(color: colorScheme.onSurfaceVariant),
        );

        if (compact) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              name,
              const SizedBox(height: 4),
              value,
              const SizedBox(height: 3),
              description,
            ],
          );
        }

        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(width: 230, child: name),
            const SizedBox(width: 12),
            SizedBox(width: 130, child: value),
            const SizedBox(width: 12),
            Expanded(child: description),
          ],
        );
      },
    );
  }
}

class _TemplateConstantEntry {
  const _TemplateConstantEntry({
    required this.path,
    required this.value,
    required this.description,
  });

  final String path;
  final String value;
  final String description;
}

List<_TemplateConstantEntry> _templateConstantEntries(CalculatorTemplateOption template) {
  final moduleData = template.parametersModuleData;
  final isEt = template.code == 'einzelteile';
  final nested = isEt ? moduleData['einzelteile_params'] : moduleData['tds_glass_params'] ?? moduleData['tdsGlassParams'];
  final rawSource = nested is Map
      ? Map<String, dynamic>.from(nested)
      : moduleData;
  final values = <String, Object?>{};

  void flatten(Object? value, String path) {
    if (value is Map) {
      final entries = value.entries.toList()
        ..sort((a, b) => '${a.key}'.compareTo('${b.key}'));
      if (entries.isEmpty && path.isNotEmpty) {
        values[path] = const <String, dynamic>{};
      }
      for (final entry in entries) {
        final key = '${entry.key}'.trim();
        flatten(entry.value, path.isEmpty ? key : '$path.$key');
      }
      return;
    }
    if (path.isNotEmpty) values[path] = value;
  }

  if (!isEt) flatten(template.roofParameters, '');
  flatten(rawSource, '');
  return values.entries
      .map(
        (entry) => _TemplateConstantEntry(
          path: entry.key,
          value: _templateConstantValue(entry.value),
          description: isEt ? '${(moduleData['descriptions'] as Map?)?[entry.key] ?? ''}' : _templateConstantDescription(entry.key),
        ),
      )
      .toList(growable: false)
    ..sort((a, b) => a.path.compareTo(b.path));
}

String _templateConstantValue(Object? value) {
  if (value == null) return '—';
  if (value is String) return value;
  if (value is num || value is bool) return '$value';
  return jsonEncode(value);
}

String _templateConstantDescription(String path) {
  final parts = path.split('.');
  final key = parts.last;
  final normalizedKey = _constantCamelKey(key);
  const descriptions = <String, String>{
    'beamWidthMm': 'Visible structural-beam width used to calculate the number and spacing of roof fields, in millimetres.',
    'backOffsetMm': 'Rear deduction from the entered module depth before the sloped beam length is calculated, in millimetres.',
    'frontOffsetMm': 'Front deduction from the entered module depth before the sloped beam length is calculated, in millimetres.',
    'glassListFrontAddMm': 'Length added to the calculated beam length for glass-list and side-glass-list cut lengths, in millimetres.',
    'glassFrontAddMm': 'Length added to the calculated beam length before a glass panel is divided along the roof depth, in millimetres.',
    'glassOverlapMm': 'Overlap added to the clear field width when the glass-panel width is calculated, in millimetres.',
    'defaultMaxGlassFieldWidthMm': 'Fallback maximum glass-panel width used when no covering-specific or manually entered limit is available, in millimetres.',
    'screwSpacingMm': 'Legacy compatibility value loaded from Parameters. The current roof engine does not use it to derive screw quantities.',
    'profileSplitThresholdMm': 'Maximum one-piece length for general profiles; longer calculated lengths are divided into the required number of pieces, in millimetres.',
    'allowLowerWidthFallback': 'Allows the TDS standard-set lookup to use the nearest lower available matrix width only after the normal width lookup has no matching row.',
    'allowLowerDepthFallback': 'Allows the TDS standard-set lookup to use the nearest lower available matrix depth only after the requested-depth and widest-module-depth lookups have no matching row.',
    'coatingMaxLengthMm': 'Legacy special-color parameter retained for compatibility. The current roof engine does not consume it directly.',
    'manualProfileReviewLengthMm': 'Legacy profile-review threshold retained in Parameters. The current roof engine does not consume it directly.',
    'defaultGlassDepthFieldCount': 'Legacy compatibility value retained in Parameters. The current engine starts with one depth field and increases the count from singleGlassFieldMaxBeamLengthMm.',
    'glassDepthJointGapMm': 'Clear gap deducted for every joint between glass panels divided along the roof depth, in millimetres.',
    'singleGlassFieldMaxBeamLengthMm': 'Maximum sloped beam length covered by one glass field along the roof depth, in millimetres.',
    'coatingMinOrderValue': 'Legacy special-color minimum-order value retained for compatibility. The current roof engine does not consume it directly.',
    'coatingExtraPct': 'Legacy special-color overhead percentage retained for compatibility. The current roof engine does not consume it directly.',
    'specialColorSourceProfileColorDefaultCode': 'Default stock/source profile color selected for Sonderfarbe. Use one of the standard color codes or BLANK for uncoated aluminium.',
    'postLengthMm': 'Fallback standard post length used when a more specific set or catalog length is unavailable, in millimetres.',
    'pvcPipeLengthMm': 'Calculated length of one PVC downpipe piece, in millimetres.',
    'wallSealExtraM': 'Extra allowance added to the calculated wall-profile length when the wall-seal quantity is derived, in metres.',
    'maxPostSpanMm': 'Maximum target distance between front posts used to derive the required post count, in millimetres.',
    'minRoofAngleDeg': 'Smallest roof angle accepted by the calculation, in degrees.',
    'maxRoofAngleDeg': 'Largest roof angle accepted by the calculation, in degrees.',
    'wallGutterBlendeClearanceMm': 'Clearance deducted from the beam step before the glass-panel width is calculated, in millimetres.',
    'wallGutterBlendePerGlassBay': 'Number of wall/gutter cover pieces calculated for each glass bay.',
    'beamStockLengthsMm': 'Commercial beam lengths used by the legacy-compatible glass-seal quantity formula, in millimetres.',
    'manualSetContentArticleNos': 'Catalog articles that may be added manually in Set Contents. Every calculated article may be overridden there.',
    'sourceWorkbook': 'Workbook from which this parameter set was imported; retained for traceability only.',
    'sourceSheet': 'Workbook sheet from which the value was imported; retained for traceability only.',
    'sourceRange': 'Workbook range from which the value was imported; retained for traceability only.',
  };
  final known = descriptions[normalizedKey];
  if (known != null) return known;

  if (path.startsWith('componentArticleMap.') || path.startsWith('component_article_map.')) {
    return 'Catalog article used for the ${_constantWords(key)} construction component generated by the roof BOM.';
  }
  if (path.startsWith('accessoryArticleMap.') || path.startsWith('accessory_article_map.')) {
    return 'Catalog article used for the calculated ${_constantWords(key)} accessory.';
  }
  if (path.startsWith('glassMaxFieldWidthByThicknessMm.') ||
      path.startsWith('glass_max_field_width_by_thickness_mm.')) {
    return 'Maximum permitted glass-panel width for ${key.trim()} mm glass, in millimetres.';
  }
  if (path.startsWith('staticBeamPositionRules.') ||
      path.startsWith('static_beam_position_rules.')) {
    final position = parts.length > 1 ? _constantWords(parts[1]) : 'selected mounting position';
    const fieldDescriptions = <String, String>{
      'label': 'Display label for this Statikträger mounting position.',
      'lengthSubtractMm': 'Length deducted from the overall roof width for this Statikträger mounting position, in millimetres.',
      'endCapCount': 'Number of Statikträger end caps calculated for this mounting position.',
      'instructionCode': 'Instruction type used to generate additional installation information for this mounting position.',
      'instructionMediaFilename': 'Original media filename displayed with the installation instruction for this mounting position.',
    };
    return '${fieldDescriptions[normalizedKey] ?? 'Calculation setting for this Statikträger mounting position.'} Position: $position.';
  }
  if (path.startsWith('glassCountOffsetsByModel.') || path.startsWith('glass_count_offsets_by_model.')) {
    final model = parts.length > 1 ? parts[1] : 'selected';
    final role = parts.length > 2 ? parts[2] : 'module';
    return 'Adjustment applied to the calculated number of glass fields for model $model and module role $role.';
  }
  if (path.startsWith('source_settings.source_cells.') ||
      path.startsWith('sourceSettings.sourceCells.')) {
    return 'Original workbook cell used to import ${_constantWords(key)}; retained for traceability only.';
  }
  if (path.startsWith('source_settings.') || path.startsWith('sourceSettings.')) {
    return 'Import-source metadata retained for traceability; it does not change the calculation by itself.';
  }
  if (RegExp(r'^beamStockLengthsMm\.\d+$').hasMatch(path) ||
      RegExp(r'^beam_stock_lengths_mm\.\d+$').hasMatch(path)) {
    return 'One available beam stock length, in millimetres.';
  }
  if (RegExp(r'^manualSetContentArticleNos\.\d+$').hasMatch(path) ||
      RegExp(r'^manual_set_content_article_nos\.\d+$').hasMatch(path)) {
    return 'One catalog article allowed for manual insertion in Set Contents.';
  }
  return 'Template parameter used by the selected roof calculation.';
}

String _constantCamelKey(String value) {
  final parts = value.split('_');
  if (parts.length == 1) return value;
  return parts.first +
      parts.skip(1).map((part) {
        if (part.isEmpty) return '';
        return '${part[0].toUpperCase()}${part.substring(1)}';
      }).join();
}

String _constantWords(String value) {
  return value
      .replaceAll('_', ' ')
      .replaceAllMapped(RegExp(r'([a-z0-9])([A-Z])'), (match) => '${match.group(1)} ${match.group(2)}')
      .toLowerCase();
}


class _DimensionsStep extends StatefulWidget {
  const _DimensionsStep({
    required this.draft,
    required this.notifier,
    required this.selectedRoofModel,
    required this.selectedTemplate,
    required this.isLoadedCalculation,
    required this.onModuleFocusChanged,
  });

  final CalculatorDraft draft;
  final CalculatorDraftNotifier notifier;
  final CalculatorOption? selectedRoofModel;
  final CalculatorTemplateOption? selectedTemplate;
  final bool isLoadedCalculation;
  final ValueChanged<int?> onModuleFocusChanged;

  @override
  State<_DimensionsStep> createState() => _DimensionsStepState();
}

class _DimensionsStepState extends State<_DimensionsStep> {
  late final TextEditingController _width;
  late final TextEditingController _depth;
  late final TextEditingController _height;
  late final TextEditingController _frontHeight;
  late final TextEditingController _angle;
  late final FocusNode _frontHeightFocus;
  String? _angleErrorText;
  String? _seededStaticBeamMethodTemplateId;
  String? _seededAngleModelCode;
  int? _selectedModuleIndex;

  @override
  void initState() {
    super.initState();
    _width = TextEditingController(text: widget.draft.widthMm?.toString() ?? '');
    _depth = TextEditingController(text: widget.draft.depthMm?.toString() ?? '');
    _height = TextEditingController(text: widget.draft.heightMm?.toString() ?? '');
    _frontHeight = TextEditingController(text: widget.draft.roofFrontHeightMm?.toString() ?? '');
    _angle = TextEditingController(text: _effectiveAngle(widget.draft)?.toString() ?? '');
    _frontHeightFocus = FocusNode()..addListener(_onFrontHeightFocusChanged);
    _angleErrorText = _angleValidationMessage(_angle.text);
    _syncModelDrivenState();
  }

  @override
  void didUpdateWidget(covariant _DimensionsStep oldWidget) {
    super.didUpdateWidget(oldWidget);
    _sync(_width, widget.draft.widthMm);
    _sync(_depth, widget.draft.depthMm);
    _sync(_height, widget.draft.heightMm);
    _sync(_frontHeight, widget.draft.roofFrontHeightMm);
    _sync(_angle, _effectiveAngle(widget.draft));
    _angleErrorText = _angleValidationMessage(_angle.text);
    _syncModelDrivenState();
    final depthChanged = _effectiveDepth(oldWidget.draft) != _effectiveDepth(widget.draft);
    if (depthChanged || oldWidget.draft.roofAngleDeg != widget.draft.roofAngleDeg) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _fillCalculatedHeights(depthChanged: depthChanged);
      });
    }
    // A newly appearing depth cut of the profiles switches the Statikträger on; switching it off
    // afterwards is kept (the server then warns with static_beam_required).
    if (!widget.draft.addStaticBeamAssembly
        && !_hasProfileCut(oldWidget)
        && _hasProfileCut(widget)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) widget.notifier.setAddStaticBeamAssembly(true);
      });
    }
  }

  static bool _hasProfileCut(_DimensionsStep step) => calculateRoofGeometryForDraft(
        draft: step.draft,
        template: step.selectedTemplate,
        model: step.selectedRoofModel,
      ).modules.any((module) => module.profileCutPositionsMm.isNotEmpty);

  void _sync(TextEditingController controller, int? value) {
    final text = value?.toString() ?? '';
    if (controller.text != text) controller.text = text;
  }

  @override
  void dispose() {
    _frontHeightFocus.removeListener(_onFrontHeightFocusChanged);
    _frontHeightFocus.dispose();
    _width.dispose();
    _depth.dispose();
    _height.dispose();
    _frontHeight.dispose();
    _angle.dispose();
    super.dispose();
  }

  int get _minRoofAngleDeg => widget.selectedTemplate?.minRoofAngleDeg ?? 2;

  int get _maxRoofAngleDeg => widget.selectedTemplate?.maxRoofAngleDeg ?? 14;

  int _clampRoofAngle(int value) => value.clamp(_minRoofAngleDeg, _maxRoofAngleDeg).toInt();

  String? _angleValidationMessage(String value) {
    final parsed = int.tryParse(value.trim());
    if (parsed == null) return 'Enter $_minRoofAngleDeg–$_maxRoofAngleDeg°';
    if (parsed < _minRoofAngleDeg || parsed > _maxRoofAngleDeg) {
      return 'Allowed $_minRoofAngleDeg–$_maxRoofAngleDeg°';
    }
    return null;
  }

  void _syncModelDrivenState() {
    final roles = _moduleRolesFor(widget.selectedRoofModel);
    final needsModuleSeed = !widget.isLoadedCalculation && widget.draft.setContents.isEmpty;
    final firstModule = widget.draft.setContents.firstOrNull;
    final needsDimensionSeed = !widget.isLoadedCalculation &&
        firstModule != null &&
        ((widget.draft.widthMm != null && firstModule.moduleWidthMm == null) ||
            (widget.draft.depthMm != null && firstModule.moduleDepthMm == null));
    final templateId = widget.selectedTemplate?.id;
    final needsStaticBeamMethodSeed = !widget.isLoadedCalculation &&
        templateId != null &&
        _seededStaticBeamMethodTemplateId != templateId;
    final rawDefaultAngle = _defaultAngleFor(widget.selectedRoofModel);
    final defaultAngle = rawDefaultAngle == null ? null : _clampRoofAngle(rawDefaultAngle);
    final modelCode = widget.selectedRoofModel?.code;
    final needsAngleSeed = !widget.isLoadedCalculation && modelCode != null &&
        _seededAngleModelCode != modelCode && _effectiveAngle(widget.draft) == null && defaultAngle != null;
    if (!widget.isLoadedCalculation && modelCode != null) _seededAngleModelCode = modelCode;
    if (needsStaticBeamMethodSeed) _seededStaticBeamMethodTemplateId = templateId;
    final rearHeight = _effectiveRearHeight(widget.draft);
    final frontHeight = widget.draft.roofFrontHeightMm;
    final needsFrontHeightCorrection = !widget.isLoadedCalculation &&
        rearHeight != null &&
        frontHeight != null &&
        frontHeight > rearHeight;
    if (!needsModuleSeed &&
        !needsDimensionSeed &&
        !needsAngleSeed &&
        !needsStaticBeamMethodSeed &&
        !needsFrontHeightCorrection) {
      return;
    }

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || widget.isLoadedCalculation) return;
      if (needsModuleSeed || needsDimensionSeed) widget.notifier.setSetContentModuleRoles(roles);
      if (needsStaticBeamMethodSeed) {
        widget.notifier.setStaticBeamLengthCalculationMethod(
          widget.selectedTemplate!.statiktragerLengthCalculationDefaultMethod,
        );
      }
      if (needsAngleSeed) {
        widget.notifier.setRoofAngleValue(defaultAngle);
      } else if (needsFrontHeightCorrection) {
        widget.notifier.setRoofFrontHeightValue(rearHeight);
      }
    });
  }

  int? _effectiveRearHeight(CalculatorDraft draft) => draft.roofRearHeightMm ?? draft.heightMm;

  int? _effectiveAngle(CalculatorDraft draft) {
    if (draft.roofAngleDeg != null) return draft.roofAngleDeg;
    final rear = _effectiveRearHeight(draft);
    final front = draft.roofFrontHeightMm;
    final depth = _effectiveDepth(draft);
    if (rear == null || front == null || depth == null || depth <= 0) return null;
    return _clampRoofAngle((math.atan((rear - front) / depth) * 180 / math.pi).round());
  }

  int? _effectiveDepth(CalculatorDraft draft) {
    if (draft.depthMm != null) return draft.depthMm;
    return draft.setContents
        .map((tab) => tab.moduleDepthMm)
        .whereType<int>()
        .fold<int?>(null, (maxDepth, value) => maxDepth == null || value > maxDepth ? value : maxDepth);
  }

  void _onHeightChanged(String value) {
    widget.notifier.setHeight(value);
    final parsed = int.tryParse(value.trim());
    if (parsed != null && widget.draft.roofAngleDeg != null) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _recalculateFrontHeightFromAngle(widget.draft.roofAngleDeg, rearHeight: parsed),
      );
    }
  }

  void _onDepthChanged(String value) {
    widget.notifier.setDepth(value);
    final parsed = int.tryParse(value.trim());
    if (parsed != null && widget.draft.roofAngleDeg != null) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _recalculateFrontHeightFromAngle(widget.draft.roofAngleDeg, depthMm: parsed),
      );
    }
  }

  void _onAngleChanged(String value) {
    final error = _angleValidationMessage(value);
    if (_angleErrorText != error) setState(() => _angleErrorText = error);
    final angle = int.tryParse(value.trim());
    if (angle == null) {
      widget.notifier.setRoofAngle(value);
      return;
    }
    widget.notifier.setRoofAngleValue(angle);
    if (error != null) return;
    _recalculateFrontHeightFromAngle(angle);
  }

  void _onFrontHeightChanged(String value) {
    final parsed = int.tryParse(value.trim());
    if (parsed == null) {
      widget.notifier.setRoofFrontHeight(value);
      return;
    }
    final rear = _effectiveRearHeight(widget.draft);
    final depth = _effectiveDepth(widget.draft);
    final front = rear != null && parsed > rear ? rear : parsed;
    if (front != parsed) _sync(_frontHeight, front > 0 ? front : null);
    widget.notifier.setRoofFrontHeightValue(front > 0 ? front : null);
    if (rear == null || depth == null || depth <= 0) return;
    final rawAngle = (math.atan((rear - front) / depth) * 180 / math.pi).round();
    final angle = _clampRoofAngle(rawAngle);
    _sync(_angle, angle);
    if (_angleErrorText != null) setState(() => _angleErrorText = null);
    widget.notifier.setRoofAngleValue(angle);
  }

  void _onFrontHeightFocusChanged() {
    if (_frontHeightFocus.hasFocus) return;
    final front = int.tryParse(_frontHeight.text.trim());
    final rear = _effectiveRearHeight(widget.draft);
    final depth = _effectiveDepth(widget.draft);
    if (front == null || rear == null || depth == null || depth <= 0) return;
    final rawAngle = (math.atan((rear - front) / depth) * 180 / math.pi).round();
    final angle = _clampRoofAngle(rawAngle);
    if (rawAngle != angle) {
      _recalculateFrontHeightFromAngle(angle, rearHeight: rear, depthMm: depth);
    }
  }

  // Empty Höhe UKW / UKR get the values the calculation uses as soon as angle and depth are known (UKW: template
  // default, or from UKR and the angle; UKR from UKW, depth and angle). A depth change (also of a module) keeps UKR
  // on the angle, as typing the depth does. A field the user clears stays empty until angle or depth change.
  void _fillCalculatedHeights({required bool depthChanged}) {
    final draft = widget.draft;
    final angle = draft.roofAngleDeg;
    final depth = _effectiveDepth(draft);
    if (angle == null || _angleErrorText != null || depth == null || depth <= 0) return;
    final front = draft.roofFrontHeightMm;
    final rear = _effectiveRearHeight(draft) ??
        (front != null
            ? (front + math.tan(angle * math.pi / 180) * depth).round()
            : widget.selectedTemplate?.defaultHeightMm);
    if (rear == null) return;
    if (_effectiveRearHeight(draft) == null) widget.notifier.setHeight('$rear');
    if (front == null || depthChanged) {
      _recalculateFrontHeightFromAngle(angle, rearHeight: rear, depthMm: depth, fillEmpty: true);
    }
  }

  void _recalculateFrontHeightFromAngle(int? angle, {int? rearHeight, int? depthMm, bool fillEmpty = false}) {
    if (!fillEmpty && _frontHeight.text.trim().isEmpty) return;
    final rear = rearHeight ?? _effectiveRearHeight(widget.draft);
    final depth = depthMm ?? _effectiveDepth(widget.draft);
    if (angle == null || rear == null || depth == null || depth <= 0) return;
    final calculatedFront = (rear - math.tan(angle * math.pi / 180) * depth).round();
    final front = calculatedFront > rear ? rear : calculatedFront;
    final effectiveFront = front > 0 ? front : null;
    _sync(_frontHeight, effectiveFront);
    widget.notifier.setRoofFrontHeightValue(effectiveFront);
  }

  void _setModuleFocus(int? value) {
    if (_selectedModuleIndex != value) {
      setState(() => _selectedModuleIndex = value);
    }
    widget.onModuleFocusChanged(value);
  }

  void _updateModulesFromModel() {
    _setModuleFocus(null);
    widget.notifier.setSetContentModuleRoles(_moduleRolesFor(widget.selectedRoofModel));
  }

  @override
  Widget build(BuildContext context) {
    final moduleRoles = _moduleRolesFor(widget.selectedRoofModel);
    final roofCalculation = calculateRoofGeometryForDraft(
      draft: widget.draft,
      template: widget.selectedTemplate,
      model: widget.selectedRoofModel,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Dimensions', style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 8),
        const Text(
          'Enter the main dimensions and module dimensions. Modules follow the selected roof model segment_order and are highlighted in the geometry preview while editing.',
        ),
        const SizedBox(height: 20),
        Wrap(
          spacing: 16,
          runSpacing: 16,
          crossAxisAlignment: WrapCrossAlignment.start,
          children: [
            Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _NumberField(label: 'Width mm', controller: _width, onChanged: widget.notifier.setWidth),
                const SizedBox(height: 16),
                _NumberField(label: 'Depth mm', controller: _depth, onChanged: _onDepthChanged),
              ],
            ),
            Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _NumberField(label: 'Höhe UKW', controller: _height, onChanged: _onHeightChanged),
                const SizedBox(height: 16),
                _NumberField(
                  label: 'Höhe UKR',
                  controller: _frontHeight,
                  focusNode: _frontHeightFocus,
                  onChanged: _onFrontHeightChanged,
                ),
              ],
            ),
            _NumberField(
              label: 'Roof angle',
              controller: _angle,
              onChanged: _onAngleChanged,
              suffixText: '°',
              errorText: _angleErrorText,
            ),
          ],
        ),
        const SizedBox(height: 24),
        _RoofCalculationParamsCard(
          forceOddBeams: widget.draft.forceOddBeams,
          onForceOddBeamsChanged: widget.notifier.setForceOddBeams,
          wallMounted: widget.draft.wallMounted,
          addStaticBeamAssembly: widget.draft.addStaticBeamAssembly,
          staticBeamPositionCode: widget.draft.staticBeamPositionCode,
          staticBeamLengthCalculationMethod:
              widget.draft.staticBeamLengthCalculationMethod,
          staticBeamLengthCalculationMethods:
              widget.selectedTemplate?.statiktragerLengthCalculationMethods ??
                  const [],
          onAddStaticBeamAssemblyChanged:
              widget.notifier.setAddStaticBeamAssembly,
          onStaticBeamPositionChanged:
              widget.notifier.setStaticBeamPositionCode,
          onStaticBeamLengthCalculationMethodChanged:
              widget.notifier.setStaticBeamLengthCalculationMethod,
        ),
        const SizedBox(height: 16),
        _SetContentModuleDimensionsEditor(
          draft: widget.draft,
          moduleRoles: moduleRoles,
          selectedRoofModel: widget.selectedRoofModel,
          onUpdateModules: _updateModulesFromModel,
          onIncrementModuleCount: widget.notifier.incrementSetContentModuleCount,
          onRemoveModule: widget.notifier.removeSetContentTab,
          onModuleGeometryChanged: widget.notifier.updateSetContentModuleGeometry,
          onManufacturingSplitChanged:
              widget.notifier.updateSetContentModuleManufacturingSplit,
          onModuleFocusChanged: _setModuleFocus,
          selectedModuleIndex: _selectedModuleIndex,
          calculatedModules: roofCalculation.modules,
        ),
      ],
    );
  }
}

class _SetContentModuleDimensionsEditor extends StatelessWidget {
  const _SetContentModuleDimensionsEditor({
    required this.draft,
    required this.moduleRoles,
    required this.selectedRoofModel,
    required this.onUpdateModules,
    required this.onIncrementModuleCount,
    required this.onRemoveModule,
    required this.onModuleGeometryChanged,
    required this.onManufacturingSplitChanged,
    required this.onModuleFocusChanged,
    required this.selectedModuleIndex,
    required this.calculatedModules,
  });

  final CalculatorDraft draft;
  final List<String> moduleRoles;
  final CalculatorOption? selectedRoofModel;
  final VoidCallback onUpdateModules;
  final VoidCallback onIncrementModuleCount;
  final ValueChanged<int> onRemoveModule;
  final void Function(int tabIndex, String key, String value) onModuleGeometryChanged;
  final void Function(
    int tabIndex,
    String kind,
    String mode,
    List<int> cutPositionsMm,
  ) onManufacturingSplitChanged;
  final ValueChanged<int?> onModuleFocusChanged;
  final int? selectedModuleIndex;
  final List<RoofModuleCalculation> calculatedModules;

  bool get _lockModuleDimensions =>
      (selectedRoofModel?.code ?? draft.modelCode ?? '').trim().toUpperCase() == 'SR';

  @override
  Widget build(BuildContext context) {
    final tabs = draft.setContents.isEmpty
        ? [
            CalculatorSetContentTab(
              id: 'part-1',
              label: _moduleDisplayLabel(moduleRoles.firstOrNull ?? 'main', 1),
              geometryKey: {'role': moduleRoles.firstOrNull ?? 'main'},
              items: const [],
            ),
          ]
        : draft.setContents;
    final warnings = _moduleDimensionWarningMessages(draft, tabs: tabs);

    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Set Content modules', style: Theme.of(context).textTheme.titleSmall),
                      const SizedBox(height: 4),
                      const Text(
                        'Modules are generated from the selected roof model segment_order. Each module keeps only width and depth here; height is controlled globally.',
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 16),
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton.outlined(
                        tooltip: 'Update modules from selected roof model',
                        onPressed: onUpdateModules,
                        icon: const Icon(Icons.sync, size: 17),
                      ),
                      const SizedBox(width: 8),
                      IconButton.filledTonal(
                        tooltip: 'Add module',
                        onPressed: onIncrementModuleCount,
                        icon: const Icon(Icons.add),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            for (var i = 0; i < tabs.length; i++)
              Padding(
                padding: EdgeInsets.only(bottom: i < tabs.length - 1 ? 8 : 0),
                child: _moduleRow(context, tabs[i], i, tabs),
              ),
            if (warnings.isNotEmpty) ...[
              const SizedBox(height: 12),
              _HintCard(
                icon: Icons.warning_amber_outlined,
                title: 'Module dimensions need review',
                text: warnings.join('\n'),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _moduleRow(
    BuildContext context,
    CalculatorSetContentTab tab,
    int index,
    List<CalculatorSetContentTab> tabs,
  ) {
    final role = tab.moduleRole.isNotEmpty
        ? tab.moduleRole
        : (index < moduleRoles.length ? moduleRoles[index] : 'module_${index + 1}');
    final configuredModuleCount = moduleRoles.isEmpty ? 1 : moduleRoles.length;
    final canRemove = index >= configuredModuleCount;
    final calculated = calculatedModules
        .where((entry) => entry.role == role || entry.moduleIndex == index + 1)
        .cast<RoofModuleCalculation?>()
        .firstOrNull;
    final selected = selectedModuleIndex == index + 1;
    final colorScheme = Theme.of(context).colorScheme;
    return Focus(
      key: ValueKey('set-content-module-focus-${tab.id}'),
      onFocusChange: (hasFocus) {
        if (hasFocus) onModuleFocusChanged(index + 1);
      },
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(10),
        child: InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: () => onModuleFocusChanged(index + 1),
          child: Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: selected
                    ? colorScheme.primary.withValues(alpha: 0.72)
                    : colorScheme.outlineVariant.withValues(alpha: 0.45),
                width: selected ? 1.4 : 1,
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(
                      width: 118,
                      child: Padding(
                        padding: const EdgeInsets.only(top: 12),
                        child: Text(
                          _moduleDisplayLabel(role, index + 1),
                          style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                                fontWeight: FontWeight.w700,
                              ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    _dimensionField(
                      context,
                      tabId: tab.id,
                      fieldKey: 'width_mm',
                      label: '${_widthCodeFor(role, index)} width',
                      value: tab.moduleWidthMm,
                      maxValue: draft.widthMm,
                      index: index,
                      enabled: !_lockModuleDimensions,
                    ),
                    const SizedBox(width: 12),
                    _dimensionField(
                      context,
                      tabId: tab.id,
                      fieldKey: 'depth_mm',
                      label: 'TK${_dimensionNumberForRole(role, index)} depth',
                      value: tab.moduleDepthMm,
                      maxValue: draft.depthMm,
                      index: index,
                      enabled: !_lockModuleDimensions,
                    ),
                    const SizedBox(width: 4),
                    SizedBox(
                      width: 44,
                      child: canRemove
                          ? Padding(
                              padding: const EdgeInsets.only(top: 4),
                              child: IconButton(
                                tooltip: 'Remove manually added module',
                                onPressed: () => onRemoveModule(index),
                                icon: const Icon(Icons.delete_outline),
                              ),
                            )
                          : null,
                    ),
                  ],
                ),
                if (calculated != null)
                  Padding(
                    padding: const EdgeInsets.only(left: 130, top: 8),
                    child: Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      children: [
                        _CalculationValueChip(label: 'Beams', value: '${calculated.beamCount}'),
                        _CalculationValueChip(
                          label: 'Beam length',
                          value: '${calculated.beamLengthMm} mm',
                          highlighted: true,
                        ),
                        _CalculationValueChip(
                          label: 'Glass offset',
                          value: calculated.glassCountOffset > 0
                              ? '+${calculated.glassCountOffset}'
                              : '${calculated.glassCountOffset}',
                        ),
                      ],
                    ),
                  ),
                if (tab.moduleDepthMm != null && tab.moduleDepthMm! > 0)
                  Padding(
                    padding: const EdgeInsets.only(left: 130, right: 44, top: 10),
                    child: _ManufacturingSplitsEditor(
                      key: ValueKey('manufacturing-splits-${tab.id}'),
                      tab: tab,
                      tabs: tabs,
                      tabIndex: index,
                      calculated: calculated,
                      onChanged: onManufacturingSplitChanged,
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _dimensionField(
    BuildContext context, {
    required String tabId,
    required String fieldKey,
    required String label,
    required int? value,
    required int? maxValue,
    required int index,
    required bool enabled,
  }) {
    final error = _dimensionError(value, maxValue, fieldKey);
    return _ModuleDimensionField(
      key: ValueKey('set-content-module-$tabId-$fieldKey'),
      value: value,
      label: '$label mm',
      errorText: error,
      enabled: enabled,
      onTap: () => onModuleFocusChanged(index + 1),
      onChanged: (input) {
        onModuleFocusChanged(index + 1);
        onModuleGeometryChanged(index, fieldKey, input);
      },
    );
  }

  String _widthCodeFor(String role, int index) {
    final roofText = '${selectedRoofModel?.code ?? ''} ${selectedRoofModel?.label ?? ''}'.toLowerCase();
    final prefix = roofText.contains('rinne') ? 'BR' : 'BW';
    return '$prefix${_dimensionNumberForRole(role, index)}';
  }

  int _dimensionNumberForRole(String role, int index) {
    final normalizedRole = role.trim().toLowerCase();
    if (normalizedRole == 'main') return 1;
    if (normalizedRole == 'small') return 2;
    return index + 1;
  }

  String? _dimensionError(int? value, int? maxValue, String fieldKey) {
    if (value == null || maxValue == null || maxValue <= 0) return null;
    if (value > maxValue) return '>${_formatLengthMm(maxValue)}';
    if (fieldKey == 'width_mm') {
      final values = draft.setContents.map((tab) => tab.moduleWidthMm).whereType<int>().toList(growable: false);
      if (values.length == draft.setContents.length && values.length > 1) {
        final sum = values.fold<int>(0, (total, item) => total + item);
        if (sum != maxValue) return 'Σ ${_formatLengthMm(sum)} ≠ ${_formatLengthMm(maxValue)}';
      }
    }
    return null;
  }

}


class _ManufacturingSplitsEditor extends StatefulWidget {
  const _ManufacturingSplitsEditor({
    super.key,
    required this.tab,
    required this.tabs,
    required this.tabIndex,
    required this.calculated,
    required this.onChanged,
  });

  final CalculatorSetContentTab tab;
  final List<CalculatorSetContentTab> tabs;
  final int tabIndex;
  final RoofModuleCalculation? calculated;
  final void Function(
    int tabIndex,
    String kind,
    String mode,
    List<int> cutPositionsMm,
  ) onChanged;

  @override
  State<_ManufacturingSplitsEditor> createState() =>
      _ManufacturingSplitsEditorState();
}

class _ManufacturingSplitsEditorState
    extends State<_ManufacturingSplitsEditor> {
  late final TextEditingController _glassCuts;
  late final TextEditingController _profileCuts;
  late final FocusNode _glassCutsFocus;
  late final FocusNode _profileCutsFocus;

  @override
  void initState() {
    super.initState();
    _glassCuts = TextEditingController(text: _cutsText('glass'));
    _profileCuts = TextEditingController(text: _cutsText('profiles'));
    _glassCutsFocus = FocusNode()..addListener(_handleGlassFocus);
    _profileCutsFocus = FocusNode()..addListener(_handleProfileFocus);
  }

  @override
  void didUpdateWidget(covariant _ManufacturingSplitsEditor oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_glassCutsFocus.hasFocus) _syncController(_glassCuts, _cutsText('glass'));
    if (!_profileCutsFocus.hasFocus) {
      _syncController(_profileCuts, _cutsText('profiles'));
    }
  }

  String _cutsText(String kind) =>
      widget.tab.manufacturingSplitCuts(kind).join(', ');

  void _syncController(TextEditingController controller, String value) {
    if (controller.text == value) return;
    controller.value = TextEditingValue(
      text: value,
      selection: TextSelection.collapsed(offset: value.length),
    );
  }

  void _handleGlassFocus() {
    if (!_glassCutsFocus.hasFocus) _commitCuts('glass', _glassCuts.text);
  }

  void _handleProfileFocus() {
    if (!_profileCutsFocus.hasFocus) {
      _commitCuts('profiles', _profileCuts.text);
    }
  }

  List<int> _parseCuts(String value) {
    final cuts = value
        .split(RegExp(r'[,;\s]+'))
        .map((entry) => int.tryParse(entry.trim()))
        .whereType<int>()
        .where((entry) => entry > 0)
        .toSet()
        .toList(growable: false)
      ..sort();
    return cuts;
  }

  String? _cutsError(String kind, String value) {
    if (widget.tab.manufacturingSplitMode(kind) != 'manual') return null;
    final depthMm = widget.tab.moduleDepthMm;
    final tokens = value
        .split(RegExp(r'[,;\s]+'))
        .where((entry) => entry.trim().isNotEmpty)
        .toList(growable: false);
    if (tokens.any((entry) => int.tryParse(entry.trim()) == null)) {
      return 'Use millimetres separated by comma';
    }
    final cuts = _parseCuts(value);
    if (depthMm != null && cuts.any((entry) => entry >= depthMm)) {
      return 'Cut must be inside the module depth';
    }
    return null;
  }

  void _commitCuts(String kind, String value) {
    final mode = widget.tab.manufacturingSplitMode(kind);
    widget.onChanged(widget.tabIndex, kind, mode, _parseCuts(value));
  }

  void _setMode(String kind, String? value) {
    final allowedModes = _modeItems(kind).map((item) => item.value).whereType<String>().toSet();
    final mode = allowedModes.contains(value) ? value! : 'auto';
    final controller = kind == 'glass' ? _glassCuts : _profileCuts;

    // Avoid a circular dependency where glass follows profiles while profiles
    // follow glass. Keep the newly selected relation and return the other side
    // to its normal automatic calculation.
    if (kind == 'glass' &&
        mode == 'as_profile' &&
        widget.tab.manufacturingSplitMode('profiles') == 'as_glass') {
      widget.onChanged(widget.tabIndex, 'profiles', 'auto', const []);
    } else if (kind == 'profiles' &&
        mode == 'as_glass' &&
        widget.tab.manufacturingSplitMode('glass') == 'as_profile') {
      widget.onChanged(widget.tabIndex, 'glass', 'auto', const []);
    }

    widget.onChanged(
      widget.tabIndex,
      kind,
      mode,
      mode == 'manual' ? _parseCuts(controller.text) : const [],
    );
  }

  List<DropdownMenuItem<String>> _modeItems(String kind) {
    final items = <DropdownMenuItem<String>>[
      const DropdownMenuItem(value: 'auto', child: Text('Auto')),
      const DropdownMenuItem(value: 'manual', child: Text('Manual')),
      if (kind == 'glass')
        const DropdownMenuItem(value: 'as_profile', child: Text('As profile')),
      if (kind == 'profiles')
        const DropdownMenuItem(value: 'as_glass', child: Text('As glass')),
    ];
    final seenRoles = <String>{};
    for (var index = 0; index < widget.tabs.length; index++) {
      if (index == widget.tabIndex) continue;
      final role = widget.tabs[index].moduleRole.trim().toLowerCase();
      if (!RegExp(r'^(main|small|left|right|middle)$').hasMatch(role) ||
          !seenRoles.add(role)) {
        continue;
      }
      items.add(
        DropdownMenuItem(
          value: 'as_module:$role',
          child: Text('As ${_moduleDisplayLabel(role, index + 1)} module'),
        ),
      );
    }
    return items;
  }

  String _automaticModeHint(String kind, String mode) {
    if (mode == 'as_profile') return 'Calculated from the profile cut';
    if (mode == 'as_glass') return 'Calculated from the glass cut';
    if (mode.startsWith('as_module:')) {
      final role = mode.substring('as_module:'.length);
      final index = widget.tabs.indexWhere(
        (tab) => tab.moduleRole.trim().toLowerCase() == role,
      );
      final label = _moduleDisplayLabel(role, index >= 0 ? index + 1 : 1);
      return 'Calculated from $label module beam length';
    }
    return 'Calculated automatically';
  }

  Widget _splitRow(
    BuildContext context, {
    required String kind,
    required String label,
    required TextEditingController controller,
    required FocusNode focusNode,
    required List<int> calculatedLengths,
  }) {
    final storedMode = widget.tab.manufacturingSplitMode(kind);
    final modeItems = _modeItems(kind);
    final availableModes = modeItems
        .map((item) => item.value)
        .whereType<String>()
        .toSet();
    final mode = availableModes.contains(storedMode) ? storedMode : 'auto';
    final manual = mode == 'manual';
    final error = _cutsError(kind, controller.text);
    final piecesText = calculatedLengths.isEmpty
        ? '—'
        : calculatedLengths.map((value) => '$value mm').join(' / ');
    return LayoutBuilder(
      builder: (context, constraints) {
        Widget typeLabel() => SizedBox(
              width: 104,
              child: Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text(
                  label,
                  style: Theme.of(context).textTheme.labelLarge?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                ),
              ),
            );
        Widget modeField() => SizedBox(
              width: 210,
              child: DropdownButtonFormField<String>(
                initialValue: mode,
                isExpanded: true,
                decoration: const InputDecoration(
                  labelText: 'Mode',
                  isDense: true,
                ),
                items: modeItems,
                onChanged: (value) => _setMode(kind, value),
              ),
            );
        Widget cutsField() => SizedBox(
              width: 245,
              child: TextFormField(
                controller: controller,
                focusNode: focusNode,
                enabled: manual,
                decoration: InputDecoration(
                  labelText: 'Cut positions from wall, mm',
                  hintText: manual
                      ? 'e.g. 3900, 7000'
                      : _automaticModeHint(kind, mode),
                  helperText: manual && controller.text.trim().isEmpty
                      ? 'Empty = keep one piece'
                      : null,
                  errorText: error,
                  isDense: true,
                ),
                keyboardType: TextInputType.number,
                inputFormatters: [
                  FilteringTextInputFormatter.allow(RegExp(r'[0-9,;\s]')),
                ],
                onChanged: (value) {
                  setState(() {});
                  _commitCuts(kind, value);
                },
                onFieldSubmitted: (value) => _commitCuts(kind, value),
              ),
            );
        Widget piecesChip() => _CalculationValueChip(
              label: mode == 'auto' ? 'Auto pieces' : 'Calculated pieces',
              value: piecesText,
            );
        if (constraints.maxWidth >= 800) {
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              typeLabel(),
              const SizedBox(width: 10),
              modeField(),
              const SizedBox(width: 10),
              cutsField(),
              const SizedBox(width: 10),
              Expanded(child: piecesChip()),
            ],
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              label,
              style: Theme.of(context).textTheme.labelLarge?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
            ),
            const SizedBox(height: 6),
            modeField(),
            const SizedBox(height: 8),
            cutsField(),
            const SizedBox(height: 8),
            piecesChip(),
          ],
        );
      },
    );
  }

  @override
  void dispose() {
    _glassCutsFocus
      ..removeListener(_handleGlassFocus)
      ..dispose();
    _profileCutsFocus
      ..removeListener(_handleProfileFocus)
      ..dispose();
    _glassCuts.dispose();
    _profileCuts.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final calculated = widget.calculated;
    final glassMode = widget.tab.manufacturingSplitMode('glass');
    final profileMode = widget.tab.manufacturingSplitMode('profiles');
    final hasManualSplit =
        (glassMode == 'manual' && widget.tab.manufacturingSplitCuts('glass').isNotEmpty) ||
        (profileMode == 'manual' && widget.tab.manufacturingSplitCuts('profiles').isNotEmpty);
    final hasLinkedSplit =
        !{'auto', 'manual'}.contains(glassMode) ||
        !{'auto', 'manual'}.contains(profileMode);
    final hasCalculatedSplit =
        (calculated?.glassCutPositionsMm.isNotEmpty ?? false) ||
        (calculated?.profileCutPositionsMm.isNotEmpty ?? false);
    final showSplitStatus = hasManualSplit || hasLinkedSplit || hasCalculatedSplit;
    final colorScheme = Theme.of(context).colorScheme;
    final warningColor = Colors.amber.shade700;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (showSplitStatus) ...[
          SizedBox(
            width: 112,
            child: Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
                decoration: BoxDecoration(
                  color: Colors.orange.shade50,
                  border: Border.all(color: Colors.orange.shade300),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (hasManualSplit) ...[
                      Icon(
                        Icons.error_outline,
                        size: 18,
                        color: warningColor,
                      ),
                      const SizedBox(width: 4),
                    ],
                    Flexible(
                      child: Text(
                        hasManualSplit
                            ? 'Manual split'
                            : hasLinkedSplit
                                ? 'Linked split'
                                : 'Auto split',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.labelMedium?.copyWith(
                              fontWeight: FontWeight.w800,
                              color: Colors.orange.shade900,
                            ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(width: 8),
        ],
        Expanded(
          child: Container(
            decoration: BoxDecoration(
              border: Border.all(
                color: colorScheme.outlineVariant.withValues(alpha: 0.55),
              ),
              borderRadius: BorderRadius.circular(10),
            ),
            child: ExpansionTile(
              dense: true,
              tilePadding: const EdgeInsets.symmetric(horizontal: 12),
              childrenPadding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
              title: const Text('Manufacturing splits'),
              subtitle: const Text(
                'Glass and longitudinal beam/profile joints can be placed independently. Cut positions are measured from the wall.',
              ),
              children: [
                _splitRow(
                  context,
                  kind: 'glass',
                  label: 'Glass split',
                  controller: _glassCuts,
                  focusNode: _glassCutsFocus,
                  calculatedLengths:
                      calculated?.glassDepthSegmentLengthsMm ?? const [],
                ),
                const SizedBox(height: 10),
                _splitRow(
                  context,
                  kind: 'profiles',
                  label: 'Profile split',
                  controller: _profileCuts,
                  focusNode: _profileCutsFocus,
                  calculatedLengths:
                      calculated?.beamSegmentLengthsMm ?? const [],
                ),
                if (glassMode != 'auto' || profileMode != 'auto') ...[
                  const SizedBox(height: 10),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        Icons.warning_amber_outlined,
                        size: 18,
                        color: Theme.of(context).colorScheme.tertiary,
                      ),
                      const SizedBox(width: 6),
                      const Expanded(
                        child: Text(
                          'Selected manufacturing joints require a construction review. Add the required reinforcement, Statikträger, covers or posts manually in Set Contents.',
                        ),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }
}

List<String> _moduleDimensionWarningMessages(
  CalculatorDraft draft, {
  List<CalculatorSetContentTab>? tabs,
}) {
  final moduleTabs = tabs ?? draft.setContents;
  final warnings = <String>[];
  for (var i = 0; i < moduleTabs.length; i++) {
    final tab = moduleTabs[i];
    final label = _moduleDisplayLabel(tab.moduleRole, i + 1);
    if (draft.widthMm != null &&
        tab.moduleWidthMm != null &&
        tab.moduleWidthMm! > draft.widthMm!) {
      warnings.add(
        '$label: width ${_formatLengthMm(tab.moduleWidthMm)} is greater than main width ${_formatLengthMm(draft.widthMm)}.',
      );
    }
  }

  final widthValues = moduleTabs
      .map((tab) => tab.moduleWidthMm)
      .whereType<int>()
      .toList(growable: false);
  if (draft.widthMm != null &&
      widthValues.length == moduleTabs.length &&
      widthValues.length > 1) {
    final sum = widthValues.fold<int>(0, (total, value) => total + value);
    if (sum != draft.widthMm!) {
      warnings.add(
        'Sum of module widths ${_formatLengthMm(sum)} must equal main width ${_formatLengthMm(draft.widthMm)}.',
      );
    }
  }

  return warnings;
}


class _CalculationValueChip extends StatelessWidget {
  const _CalculationValueChip({
    required this.label,
    required this.value,
    this.prominent = false,
    this.highlighted = false,
  });

  final String label;
  final String value;
  final bool prominent;
  final bool highlighted;

  @override
  Widget build(BuildContext context) {
    final textStyle = prominent
        ? Theme.of(context).textTheme.bodyMedium
        : Theme.of(context).textTheme.bodySmall;
    return Container(
      padding: prominent
          ? const EdgeInsets.symmetric(horizontal: 14, vertical: 8)
          : const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
      decoration: BoxDecoration(
        color: highlighted
            ? Colors.lightGreen.shade100
            : Theme.of(context).colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(prominent ? 10 : 8),
      ),
      child: Text(
        '$label: $value',
        style: highlighted
            ? textStyle?.copyWith(fontWeight: FontWeight.w700)
            : textStyle,
      ),
    );
  }
}

class _StableNumberField extends StatefulWidget {
  const _StableNumberField({
    super.key,
    required this.value,
    required this.enabled,
    required this.keyboardType,
    required this.decoration,
    required this.onChanged,
    this.inputFormatters,
    this.onFocusChanged,
  });

  final String value;
  final bool enabled;
  final TextInputType keyboardType;
  final InputDecoration decoration;
  final ValueChanged<String> onChanged;
  final List<TextInputFormatter>? inputFormatters;
  final ValueChanged<bool>? onFocusChanged;

  @override
  State<_StableNumberField> createState() => _StableNumberFieldState();
}

class _StableNumberFieldState extends State<_StableNumberField> {
  late final TextEditingController _controller;
  late final FocusNode _focusNode;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.value);
    _focusNode = FocusNode()..addListener(_handleFocusChanged);
  }

  @override
  void didUpdateWidget(covariant _StableNumberField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_focusNode.hasFocus) _syncValue();
  }

  void _handleFocusChanged() {
    if (!_focusNode.hasFocus) _syncValue();
    widget.onFocusChanged?.call(_focusNode.hasFocus);
  }

  void _syncValue() {
    if (_controller.text == widget.value) return;
    _controller.value = TextEditingValue(
      text: widget.value,
      selection: TextSelection.collapsed(offset: widget.value.length),
    );
  }

  @override
  void dispose() {
    _focusNode
      ..removeListener(_handleFocusChanged)
      ..dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return TextFormField(
      controller: _controller,
      focusNode: _focusNode,
      enabled: widget.enabled,
      keyboardType: widget.keyboardType,
      inputFormatters: widget.inputFormatters,
      decoration: widget.decoration,
      onChanged: widget.onChanged,
    );
  }
}

class _ModuleDimensionField extends StatefulWidget {
  const _ModuleDimensionField({
    super.key,
    required this.value,
    required this.label,
    required this.errorText,
    required this.enabled,
    required this.onTap,
    required this.onChanged,
  });

  final int? value;
  final String label;
  final String? errorText;
  final bool enabled;
  final VoidCallback onTap;
  final ValueChanged<String> onChanged;

  @override
  State<_ModuleDimensionField> createState() => _ModuleDimensionFieldState();
}

class _ModuleDimensionFieldState extends State<_ModuleDimensionField> {
  late final TextEditingController _controller;
  late final FocusNode _focusNode;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.value?.toString() ?? '');
    _focusNode = FocusNode();
  }

  @override
  void didUpdateWidget(covariant _ModuleDimensionField oldWidget) {
    super.didUpdateWidget(oldWidget);
    final nextText = widget.value?.toString() ?? '';
    final currentValue = int.tryParse(_controller.text.trim());
    if (_controller.text != nextText && (!_focusNode.hasFocus || currentValue != widget.value)) {
      _controller.value = TextEditingValue(
        text: nextText,
        selection: TextSelection.collapsed(offset: nextText.length),
      );
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 170,
      child: TextFormField(
        controller: _controller,
        focusNode: _focusNode,
        enabled: widget.enabled,
        keyboardType: TextInputType.number,
        decoration: InputDecoration(
          labelText: widget.label,
          suffixText: 'mm',
          errorText: widget.errorText,
        ),
        onTap: widget.onTap,
        onChanged: widget.onChanged,
      ),
    );
  }
}

class _RoofCalculationParamsCard extends StatelessWidget {
  const _RoofCalculationParamsCard({
    required this.forceOddBeams,
    required this.onForceOddBeamsChanged,
    required this.wallMounted,
    required this.addStaticBeamAssembly,
    required this.staticBeamPositionCode,
    required this.staticBeamLengthCalculationMethod,
    required this.staticBeamLengthCalculationMethods,
    required this.onAddStaticBeamAssemblyChanged,
    required this.onStaticBeamPositionChanged,
    required this.onStaticBeamLengthCalculationMethodChanged,
  });

  final bool forceOddBeams;
  final ValueChanged<bool> onForceOddBeamsChanged;
  final bool wallMounted;
  final bool addStaticBeamAssembly;
  final String staticBeamPositionCode;
  final String staticBeamLengthCalculationMethod;
  final List<CalculatorOption> staticBeamLengthCalculationMethods;
  final ValueChanged<bool> onAddStaticBeamAssemblyChanged;
  final ValueChanged<String?> onStaticBeamPositionChanged;
  final ValueChanged<String?> onStaticBeamLengthCalculationMethodChanged;

  @override
  Widget build(BuildContext context) {
    final positionOptions = _staticBeamPositionOptions
        .where((option) => wallMounted || option.code != 'rear_wall')
        .toList(growable: false);
    final methodOptions = staticBeamLengthCalculationMethods.isEmpty
        ? const [
            CalculatorOption(
              id: 'legacy_rounded',
              code: 'legacy_rounded',
              label: 'Legacy rounding (1000 mm / x100 + 100 mm)',
            ),
            CalculatorOption(
              id: 'shortest_sku',
              code: 'shortest_sku',
              label: 'Shortest suitable SKU',
            ),
            CalculatorOption(
              id: 'installed_length',
              code: 'installed_length',
              label: 'Installed calculated length',
            ),
          ]
        : staticBeamLengthCalculationMethods;
    return SizedBox(
      width: double.infinity,
      child: Card(
        margin: EdgeInsets.zero,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Calculation parameters', style: Theme.of(context).textTheme.labelLarge),
              const SizedBox(height: 4),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Transform.scale(
                    scale: 0.82,
                    alignment: Alignment.centerLeft,
                    child: Switch(
                      value: forceOddBeams,
                      onChanged: onForceOddBeamsChanged,
                    ),
                  ),
                  const SizedBox(width: 2),
                  Text('Force odd beams', style: Theme.of(context).textTheme.bodySmall),
                ],
              ),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Transform.scale(
                    scale: 0.82,
                    alignment: Alignment.centerLeft,
                    child: Switch(
                      value: addStaticBeamAssembly,
                      onChanged: onAddStaticBeamAssemblyChanged,
                    ),
                  ),
                  const SizedBox(width: 2),
                  Text(
                    'Add Statikträger assembly',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
              ),
              if (addStaticBeamAssembly) ...[
                const SizedBox(height: 8),
                Wrap(
                  spacing: 12,
                  runSpacing: 12,
                  children: [
                    SizedBox(
                      width: 310,
                      child: _DropdownField(
                        label: 'Mounting type for Statikträger',
                        value: staticBeamPositionCode,
                        options: positionOptions,
                        idSelector: (option) => option.code,
                        onChanged: onStaticBeamPositionChanged,
                      ),
                    ),
                    SizedBox(
                      width: 390,
                      child: _DropdownField(
                        label: 'Statikträger length calculation method',
                        value: staticBeamLengthCalculationMethod,
                        options: methodOptions,
                        idSelector: (option) => option.code,
                        onChanged: onStaticBeamLengthCalculationMethodChanged,
                      ),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

String _roofParametersConfigurationMessage(CalculatorTemplateOption template) {
  final missing = template.roofParameterMissingKeys;
  final missingText = missing.isEmpty ? '' : ' Missing parameters: ${missing.join(', ')}.';
  return 'Open Templates → Configurator templates, select "${template.name}", then open its Template modules and configure an active module with code "parameters". '
      'Fill the tds_glass_params values in Default data JSON.$missingText';
}

List<String> _moduleRolesFor(CalculatorOption? model) => roofModuleRolesForModel(model);

Map<String, dynamic> _optionMetadata(CalculatorOption? model) {
  if (model == null) return const {};
  final rawMetadata = model.raw['metadata_json'] ?? model.raw['metadata'];
  if (rawMetadata is Map) return Map<String, dynamic>.from(rawMetadata);
  return model.raw;
}

int? _defaultAngleFor(CalculatorOption? model) {
  final metadata = _optionMetadata(model);
  return _intFromFlexible(metadata['default_angle'] ?? metadata['defaultAngle']);
}

int? _intFromFlexible(Object? value) {
  if (value is int) return value;
  if (value is num) return value.round();
  if (value is String) return int.tryParse(value.trim());
  return null;
}

String _moduleDisplayLabel(String role, int index) {
  final value = role.trim();
  if (value.isEmpty) return 'Module $index';
  return value
      .split(RegExp(r'[_\s-]+'))
      .where((part) => part.isNotEmpty)
      .map((part) => part[0].toUpperCase() + part.substring(1))
      .join(' ');
}

class _DisabledStep extends StatelessWidget {
  const _DisabledStep({required this.title, required this.text});

  final String title;
  final String text;

  @override
  Widget build(BuildContext context) {
    return _HintCard(icon: Icons.lock_outline, title: title, text: text);
  }
}

class _ModelStep extends StatelessWidget {
  const _ModelStep({
    required this.roofModelState,
    required this.draft,
    required this.mediaRepository,
    required this.onChanged,
    required this.onWallMountedChanged,
    required this.onCoveringEnabledChanged,
    required this.onMarkiseEnabledChanged,
  });

  final _RoofModelStepState roofModelState;
  final CalculatorDraft draft;
  final AdminResourceRepository mediaRepository;
  final ValueChanged<String?> onChanged;
  final ValueChanged<bool> onWallMountedChanged;
  final ValueChanged<bool> onCoveringEnabledChanged;
  final ValueChanged<bool> onMarkiseEnabledChanged;

  @override
  Widget build(BuildContext context) {
    if (!roofModelState.required) {
      return const _DisabledStep(
        title: 'Model / construction type is not configured',
        text: 'No roof models exist for the selected product family. This step is skipped for the current calculation.',
      );
    }

    if (roofModelState.options.isEmpty) {
      return const _HintCard(
        icon: Icons.warning_amber_outlined,
        title: 'No roof models for selected template',
        text: 'Roof models exist for this product family, so Model is required. Link one or more roof models to the selected configurator template, or choose another template.',
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Model / construction type', style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 8),
        const Text('Roof models are filtered by both product family and configurator template.'),
        const SizedBox(height: 20),
        _DropdownField(
          label: 'Model / construction type',
          value: draft.modelCode,
          options: roofModelState.options,
          idSelector: (option) => option.code,
          onChanged: onChanged,
          emptyLabel: '— Model not selected —',
        ),
        const SizedBox(height: 16),
        _ModelCalculationParamsCard(
          wallMounted: draft.wallMounted,
          coveringEnabled: draft.coveringEnabled,
          markiseEnabled: draft.markiseEnabled,
          onWallMountedChanged: onWallMountedChanged,
          onCoveringEnabledChanged: onCoveringEnabledChanged,
          onMarkiseEnabledChanged: onMarkiseEnabledChanged,
        ),
        const SizedBox(height: 20),
        _RoofModelMediaPreview(
          model: roofModelState.selectedForCode(draft.modelCode),
          repository: mediaRepository,
        ),
      ],
    );
  }
}


class _ModelCalculationParamsCard extends StatelessWidget {
  const _ModelCalculationParamsCard({
    required this.wallMounted,
    required this.coveringEnabled,
    required this.markiseEnabled,
    required this.onWallMountedChanged,
    required this.onCoveringEnabledChanged,
    required this.onMarkiseEnabledChanged,
  });

  final bool wallMounted;
  final bool coveringEnabled;
  final bool markiseEnabled;
  final ValueChanged<bool> onWallMountedChanged;
  final ValueChanged<bool> onCoveringEnabledChanged;
  final ValueChanged<bool> onMarkiseEnabledChanged;

  @override
  Widget build(BuildContext context) {
    Widget toggle({
      required String label,
      required bool value,
      required ValueChanged<bool> onChanged,
    }) {
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Transform.scale(
            scale: 0.82,
            alignment: Alignment.centerLeft,
            child: Switch(value: value, onChanged: onChanged),
          ),
          const SizedBox(width: 2),
          Text(label, style: Theme.of(context).textTheme.bodySmall),
        ],
      );
    }

    return SizedBox(
      width: double.infinity,
      child: Card(
        margin: EdgeInsets.zero,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Calculation parameters', style: Theme.of(context).textTheme.labelLarge),
              const SizedBox(height: 4),
              Wrap(
                spacing: 18,
                runSpacing: 2,
                children: [
                  toggle(
                    label: 'Wandmontage',
                    value: wallMounted,
                    onChanged: onWallMountedChanged,
                  ),
                  toggle(
                    label: 'Add Covering',
                    value: coveringEnabled,
                    onChanged: onCoveringEnabledChanged,
                  ),
                  toggle(
                    label: 'Add Markise',
                    value: markiseEnabled,
                    onChanged: onMarkiseEnabledChanged,
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}


class _RoofModelMediaPreview extends StatelessWidget {
  const _RoofModelMediaPreview({
    required this.model,
    required this.repository,
  });

  final CalculatorOption? model;
  final AdminResourceRepository repository;

  @override
  Widget build(BuildContext context) {
    final mediaRef = _mediaRef;
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Container(
      width: double.infinity,
      constraints: const BoxConstraints(minHeight: 180),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerHighest.withValues(alpha: 0.54),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: colorScheme.outlineVariant),
      ),
      child: mediaRef == null
          ? Row(
              children: [
                Icon(Icons.image_not_supported_outlined, color: colorScheme.onSurfaceVariant),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    model == null
                        ? 'Select a roof model to show its default reference image.'
                        : 'No default image is linked to this roof model yet.',
                    style: theme.textTheme.bodyMedium?.copyWith(color: colorScheme.onSurfaceVariant),
                  ),
                ),
              ],
            )
          : _RoofModelMediaFrame(
              mediaRef: mediaRef,
              repository: repository,
            ),
    );
  }

  MediaFileRef? get _mediaRef {
    final currentModel = model;
    if (currentModel == null) return null;
    final fileId = _firstString(
      currentModel.raw['media_file_id'],
      currentModel.raw['default_media_file_id'],
      currentModel.raw['image_file_id'],
    );
    if (fileId == null || fileId.isEmpty) return null;

    return MediaFileRef(
      fileId: fileId,
      fieldKey: 'catalog_media.file_id',
      label: currentModel.label.isNotEmpty ? currentModel.label : 'Roof model image',
    );
  }
}

class _RoofModelMediaFrame extends StatefulWidget {
  const _RoofModelMediaFrame({
    required this.mediaRef,
    required this.repository,
  });

  final MediaFileRef mediaRef;
  final AdminResourceRepository repository;

  @override
  State<_RoofModelMediaFrame> createState() => _RoofModelMediaFrameState();
}

class _RoofModelMediaFrameState extends State<_RoofModelMediaFrame> {
  late Future<ApiBinaryResponse> _imageFuture;

  @override
  void initState() {
    super.initState();
    _imageFuture = _catalogMediaFuture(widget.repository, widget.mediaRef.fileId);
  }

  @override
  void didUpdateWidget(covariant _RoofModelMediaFrame oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.mediaRef.fileId != widget.mediaRef.fileId) {
      _imageFuture = _catalogMediaFuture(widget.repository, widget.mediaRef.fileId);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return SizedBox(
      height: 220,
      child: Stack(
        fit: StackFit.expand,
        children: [
          FutureBuilder<ApiBinaryResponse>(
            future: _imageFuture,
            builder: (context, snapshot) {
              if (snapshot.connectionState != ConnectionState.done) {
                return const Center(
                  child: SizedBox(
                    width: 24,
                    height: 24,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                );
              }

              final response = snapshot.data;
              if (snapshot.hasError || response == null || response.bytes.isEmpty) {
                return const Center(child: Icon(Icons.broken_image_outlined));
              }

              return Padding(
                padding: const EdgeInsets.all(8),
                child: Image.memory(
                  response.bytes,
                  fit: BoxFit.contain,
                  errorBuilder: (_, __, ___) => const Center(child: Icon(Icons.broken_image_outlined)),
                ),
              );
            },
          ),
          Positioned(
            top: 4,
            right: 4,
            child: Material(
              color: colorScheme.surface.withValues(alpha: 0.86),
              borderRadius: BorderRadius.circular(18),
              child: IconButton(
                visualDensity: VisualDensity.compact,
                iconSize: 18,
                tooltip: 'Preview media',
                onPressed: () => showDialog<void>(
                  context: context,
                  builder: (_) => MediaPreviewDialog(
                    repository: widget.repository,
                    files: [widget.mediaRef],
                  ),
                ),
                icon: const Icon(Icons.open_in_full_rounded),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

String? _firstString(Object? first, [Object? second, Object? third]) {
  for (final value in [first, second, third]) {
    if (value is String && value.trim().isNotEmpty) return value.trim();
  }
  return null;
}

String? _coveringDisplayName(
  List<CalculatorOption> options,
  String? coveringCode,
) {
  return options
          .where((option) => option.code == coveringCode || option.id == coveringCode)
          .firstOrNull
          ?.label ??
      coveringCode;
}

class _CoveringStep extends StatefulWidget {
  const _CoveringStep({
    required this.draft,
    required this.selectedTemplate,
    required this.selectedRoofModel,
    required this.notifier,
    required this.options,
    required this.onCoveringEnabledChanged,
    required this.onMarkiseEnabledChanged,
    required this.isLoadedCalculation,
    required this.onModuleFocusChanged,
    required this.onGlassFieldFocusChanged,
  });

  final CalculatorDraft draft;
  final CalculatorTemplateOption? selectedTemplate;
  final CalculatorOption? selectedRoofModel;
  final CalculatorDraftNotifier notifier;
  final List<CalculatorOption> options;
  final ValueChanged<bool> onCoveringEnabledChanged;
  final ValueChanged<bool> onMarkiseEnabledChanged;
  final bool isLoadedCalculation;
  final ValueChanged<int?> onModuleFocusChanged;
  final ValueChanged<int?> onGlassFieldFocusChanged;

  @override
  State<_CoveringStep> createState() => _CoveringStepState();
}

class _CoveringStepState extends State<_CoveringStep> {
  int? _selectedModuleIndex;

  @override
  void initState() {
    super.initState();
    _syncModulesFromModel();
  }

  @override
  void didUpdateWidget(covariant _CoveringStep oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncModulesFromModel();
  }

  void _syncModulesFromModel() {
    if (widget.isLoadedCalculation || widget.draft.setContents.isNotEmpty) return;
    final roles = _moduleRolesFor(widget.selectedRoofModel);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || widget.isLoadedCalculation || widget.draft.setContents.isNotEmpty) return;
      widget.notifier.setSetContentModuleRoles(roles);
    });
  }

  @override
  Widget build(BuildContext context) {
    final roofCalculation = calculateRoofGeometryForDraft(
      draft: widget.draft,
      template: widget.selectedTemplate,
      model: widget.selectedRoofModel,
    );
    final tabs = widget.draft.setContents;
    RoofModuleCalculation? calculatedModule(int index) => roofCalculation.modules
        .where((module) => module.moduleIndex == index + 1)
        .firstOrNull;
    double moduleCoveringWeight(
      CalculatorSetContentTab tab,
      RoofModuleCalculation? module,
    ) {
      if (module == null || module.glassCount <= 0) return 0;
      final fieldCount = math.max(1, module.glassDepthFieldCount).toInt();
      final sheetsPerField = math.max(1, module.glassCount ~/ fieldCount).toInt();
      final fields = tab.coveringFieldsFor(fieldCount, sheetsPerField);
      final lengths = module.glassDepthSegmentLengthsMm.isEmpty
          ? [module.glassLengthMm]
          : module.glassDepthSegmentLengthsMm;
      final totalLength = lengths.fold<int>(0, (sum, value) => sum + value);
      var weightKg = 0.0;
      for (var index = 0; index < fields.length; index++) {
        final field = fields[index];
        final length = lengths[index.clamp(0, lengths.length - 1).toInt()];
        final fieldArea = totalLength <= 0
            ? module.glassAreaM2 / fieldCount
            : module.glassAreaM2 * length / totalLength;
        final primaryQuantity = field.primaryQuantity(sheetsPerField);
        final primaryCode = field.coveringCode?.trim();
        if (primaryQuantity > 0 && (primaryCode ?? '').isNotEmpty) {
          weightKg += _glassWeightKg(
            fieldArea * primaryQuantity / sheetsPerField,
            primaryCode,
          );
        }
        for (final allocation in field.allocations) {
          final code = allocation.coveringCode?.trim();
          if (allocation.quantity <= 0 || (code ?? '').isEmpty) continue;
          weightKg += _glassWeightKg(
            fieldArea * allocation.quantity / sheetsPerField,
            code,
          );
        }
      }
      return weightKg;
    }

    final totalWeight = widget.draft.coveringEnabled
        ? List<double>.generate(
            tabs.length,
            (index) => moduleCoveringWeight(
              tabs[index],
              calculatedModule(index),
            ),
          ).fold<double>(0, (sum, value) => sum + value)
        : 0.0;
    final selectedTypeCodes = tabs
        .expand((tab) => tab.moduleCoveringTypeCodes)
        .map((code) => code.trim())
        .where((code) => code.isNotEmpty)
        .toSet();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Covering is optional. Select a glass type only for the roof segments that will actually receive glass.',
        ),
        const SizedBox(height: 12),
        _CoveringParametersCard(
          coveringEnabled: widget.draft.coveringEnabled,
          markiseEnabled: widget.draft.markiseEnabled,
          onCoveringEnabledChanged: widget.onCoveringEnabledChanged,
          onMarkiseEnabledChanged: widget.onMarkiseEnabledChanged,
        ),
        const SizedBox(height: 16),
        if (tabs.isEmpty)
          const _HintCard(
            icon: Icons.warning_amber_outlined,
            title: 'Roof modules are not available',
            text: 'Select a roof model and configure its module dimensions first.',
          )
        else
          IgnorePointer(
            ignoring: !widget.draft.coveringEnabled,
            child: Opacity(
              opacity: widget.draft.coveringEnabled ? 1 : 0.5,
              child: Card(
                margin: EdgeInsets.zero,
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              'Covering Calculation',
                              style: Theme.of(context).textTheme.labelLarge,
                            ),
                          ),
                          _CalculationValueChip(
                            label: 'Total glass weight',
                            value: '${totalWeight.toStringAsFixed(1)} kg',
                            prominent: true,
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      for (var index = 0; index < tabs.length; index++)
                        Padding(
                          padding: EdgeInsets.only(
                            bottom: index < tabs.length - 1 ? 8 : 0,
                          ),
                          child: _CoveringModuleCard(
                            key: ValueKey('covering-module-${tabs[index].id}'),
                            tabIndex: index,
                            tab: tabs[index],
                            calculatedModule: calculatedModule(index),
                            selectedTemplate: widget.selectedTemplate,
                            options: widget.options,
                            selected: _selectedModuleIndex == index + 1,
                            enabled: widget.draft.coveringEnabled,
                            onCoveringChanged: (value) => widget.notifier
                                .setSetContentModuleCovering(index, value),
                            onMaxGlassFieldWidthChanged: (value) => widget.notifier
                                .setSetContentModuleMaxGlassFieldWidth(index, value),
                            onSplit: (quantity) => widget.notifier
                                .addSetContentModuleCoveringAllocation(
                                  index,
                                  quantity: quantity,
                                  totalGlassCount:
                                      calculatedModule(index)?.glassCount ?? 0,
                                ),
                            onPrimaryQuantityChanged: (quantity) =>
                                widget.notifier
                                    .setSetContentModulePrimaryCoveringQuantity(
                                      index,
                                      quantity: quantity,
                                      totalGlassCount:
                                          calculatedModule(index)?.glassCount ?? 0,
                                    ),
                            onAllocationCoveringChanged:
                                (allocationId, value) => widget.notifier
                                    .setSetContentModuleCoveringAllocationType(
                                      index,
                                      allocationId,
                                      value,
                                    ),
                            onAllocationQuantityChanged:
                                (allocationId, quantity) => widget.notifier
                                    .setSetContentModuleCoveringAllocationQuantity(
                                      index,
                                      allocationId,
                                      quantity: quantity,
                                      totalGlassCount:
                                          calculatedModule(index)?.glassCount ?? 0,
                                    ),
                            onAllocationRemoved: (allocationId) => widget.notifier
                                .removeSetContentModuleCoveringAllocation(
                                  index,
                                  allocationId,
                                ),
                            onNormalizeAllocations: (totalGlassCount) =>
                                widget.notifier
                                    .normalizeSetContentModuleCoveringAllocations(
                                      index,
                                      totalGlassCount,
                                    ),
                            onFieldsChanged: (fields, sheetsPerField) =>
                                widget.notifier.setSetContentModuleCoveringFields(
                                  index,
                                  fields,
                                  sheetsPerField: sheetsPerField,
                                ),
                            onFieldFocus: (fieldIndex) {
                              setState(() => _selectedModuleIndex = index + 1);
                              widget.onModuleFocusChanged(index + 1);
                              widget.onGlassFieldFocusChanged(fieldIndex);
                            },
                            onFocus: () {
                              setState(() => _selectedModuleIndex = index + 1);
                              widget.onModuleFocusChanged(index + 1);
                              widget.onGlassFieldFocusChanged(null);
                            },
                          ),
                        ),
                      if (selectedTypeCodes.isEmpty) ...[
                        const SizedBox(height: 10),
                        Text(
                          'No roof segment has covering selected. The supporting structure can still be calculated.',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
        if (widget.selectedTemplate != null) ...[
          const SizedBox(height: 16),
          _CoveringReferenceParametersCard(
            template: widget.selectedTemplate!,
            options: widget.options,
            selectedTypeCodes: selectedTypeCodes,
          ),
        ],
        if (widget.selectedTemplate != null &&
            !widget.selectedTemplate!.hasCompleteRoofParameters) ...[
          const SizedBox(height: 16),
          _ErrorCard(
            title: 'Roof calculation parameters are not configured',
            message: _roofParametersConfigurationMessage(widget.selectedTemplate!),
          ),
        ],
      ],
    );
  }
}

class _CoveringParametersCard extends StatelessWidget {
  const _CoveringParametersCard({
    required this.coveringEnabled,
    required this.markiseEnabled,
    required this.onCoveringEnabledChanged,
    required this.onMarkiseEnabledChanged,
  });

  final bool coveringEnabled;
  final bool markiseEnabled;
  final ValueChanged<bool> onCoveringEnabledChanged;
  final ValueChanged<bool> onMarkiseEnabledChanged;

  @override
  Widget build(BuildContext context) {
    Widget toggle({
      required String label,
      required bool value,
      required ValueChanged<bool> onChanged,
    }) {
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Transform.scale(
            scale: 0.82,
            alignment: Alignment.centerLeft,
            child: Switch(value: value, onChanged: onChanged),
          ),
          const SizedBox(width: 2),
          Text(label, style: Theme.of(context).textTheme.bodySmall),
        ],
      );
    }

    return SizedBox(
      width: double.infinity,
      child: Card(
        margin: EdgeInsets.zero,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Parameters', style: Theme.of(context).textTheme.labelLarge),
              const SizedBox(height: 4),
              Wrap(
                spacing: 18,
                runSpacing: 2,
                children: [
                  toggle(
                    label: 'Add Covering',
                    value: coveringEnabled,
                    onChanged: onCoveringEnabledChanged,
                  ),
                  toggle(
                    label: 'Add Markise',
                    value: markiseEnabled,
                    onChanged: onMarkiseEnabledChanged,
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CoveringQuantityField extends StatelessWidget {
  const _CoveringQuantityField({
    super.key,
    required this.value,
    required this.maximum,
    required this.enabled,
    required this.onChanged,
  });

  final int value;
  final int maximum;
  final bool enabled;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    final effectiveMaximum = math.max(1, maximum).toInt();
    return _StableNumberField(
      value: value.clamp(1, effectiveMaximum).toString(),
      enabled: enabled,
      keyboardType: TextInputType.number,
      inputFormatters: [
        FilteringTextInputFormatter.digitsOnly,
        TextInputFormatter.withFunction((oldValue, newValue) {
          if (newValue.text.isEmpty) return newValue;
          final parsed = int.tryParse(newValue.text);
          if (parsed == null || parsed < 1 || parsed > effectiveMaximum) {
            return oldValue;
          }
          return newValue;
        }),
      ],
      decoration: const InputDecoration(
        labelText: 'Sheets',
        isDense: true,
      ),
      onChanged: (text) {
        final parsed = int.tryParse(text);
        if (parsed != null && parsed >= 1 && parsed <= effectiveMaximum) {
          onChanged(parsed);
        }
      },
    );
  }
}

class _CoveringModuleCard extends StatefulWidget {
  const _CoveringModuleCard({
    super.key,
    required this.tabIndex,
    required this.tab,
    required this.calculatedModule,
    required this.selectedTemplate,
    required this.options,
    required this.selected,
    required this.enabled,
    required this.onCoveringChanged,
    required this.onMaxGlassFieldWidthChanged,
    required this.onSplit,
    required this.onPrimaryQuantityChanged,
    required this.onAllocationCoveringChanged,
    required this.onAllocationQuantityChanged,
    required this.onAllocationRemoved,
    required this.onNormalizeAllocations,
    required this.onFieldsChanged,
    required this.onFieldFocus,
    required this.onFocus,
  });

  final int tabIndex;
  final CalculatorSetContentTab tab;
  final RoofModuleCalculation? calculatedModule;
  final CalculatorTemplateOption? selectedTemplate;
  final List<CalculatorOption> options;
  final bool selected;
  final bool enabled;
  final ValueChanged<String?> onCoveringChanged;
  final ValueChanged<int?> onMaxGlassFieldWidthChanged;
  final ValueChanged<int> onSplit;
  final ValueChanged<int> onPrimaryQuantityChanged;
  final void Function(String allocationId, String? value)
      onAllocationCoveringChanged;
  final void Function(String allocationId, int quantity)
      onAllocationQuantityChanged;
  final ValueChanged<String> onAllocationRemoved;
  final ValueChanged<int> onNormalizeAllocations;
  final void Function(
    List<CalculatorCoveringField> fields,
    int sheetsPerField,
  ) onFieldsChanged;
  final ValueChanged<int> onFieldFocus;
  final VoidCallback onFocus;

  @override
  State<_CoveringModuleCard> createState() => _CoveringModuleCardState();
}

class _CoveringModuleCardState extends State<_CoveringModuleCard> {
  late final TextEditingController _maxWidth;
  String? _errorText;

  @override
  void initState() {
    super.initState();
    _maxWidth = TextEditingController(text: _widthText);
    _errorText = _validationMessage(_maxWidth.text);
    _seedWidth();
    _normalizeAllocations();
  }

  @override
  void didUpdateWidget(covariant _CoveringModuleCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    final text = _widthText;
    if (_maxWidth.text != text) _maxWidth.text = text;
    _errorText = _validationMessage(_maxWidth.text);
    _seedWidth();
    _normalizeAllocations();
  }

  int get _defaultWidth =>
      widget.selectedTemplate?.defaultMaxGlassFieldWidthMm ?? 750;

  int _maximumWidthForCodes(Iterable<String?> codes) {
    final normalized = codes
        .map((code) => code?.trim() ?? '')
        .where((code) => code.isNotEmpty)
        .toList(growable: false);
    if (normalized.isEmpty) return _defaultWidth;
    return normalized
        .map(
          (code) =>
              widget.selectedTemplate?.maxGlassFieldWidthFor(code) ??
              _defaultWidth,
        )
        .reduce((left, right) => math.min(left, right).toInt());
  }

  int get _maximumWidth => _maximumWidthForCodes(
        widget.tab.moduleCoveringTypeCodes,
      );

  int get _effectiveWidth => math.min(
        widget.tab.moduleMaxGlassFieldWidthMm ?? _defaultWidth,
        _maximumWidth,
      ).toInt();

  String get _widthText => widget.enabled &&
          (widget.tab.moduleCoveringCode ?? '').trim().isNotEmpty
      ? _effectiveWidth.toString()
      : '';

  String? _validationMessage(String value) {
    if (!widget.enabled ||
        (widget.tab.moduleCoveringCode ?? '').trim().isEmpty) {
      return null;
    }
    final parsed = int.tryParse(value.trim());
    if (parsed == null || parsed <= 0) return 'Enter 1–$_maximumWidth mm';
    if (parsed > _maximumWidth) return 'Maximum: $_maximumWidth mm';
    return null;
  }

  List<CalculatorCoveringAllocation> _effectiveAllocations(
    RoofModuleCalculation module,
  ) {
    var remaining = math.max(0, module.glassCount - 1).toInt();
    final result = <CalculatorCoveringAllocation>[];
    for (final allocation in widget.tab.moduleCoveringAllocations) {
      if (remaining <= 0) break;
      final quantity = math.min(allocation.quantity, remaining).toInt();
      result.add(allocation.copyWith(quantity: quantity));
      remaining -= quantity;
    }
    return result;
  }

  int _primaryQuantity(
    RoofModuleCalculation module,
    List<CalculatorCoveringAllocation> allocations,
  ) {
    return math.max(
      0,
      module.glassCount -
          allocations.fold<int>(
            0,
            (sum, allocation) => sum + allocation.quantity,
          ),
    ).toInt();
  }

  double _areaForGlassRange(
    RoofModuleCalculation module,
    int startIndex,
    int quantity,
  ) {
    if (module.glassCount <= 0 || quantity <= 0) return 0;
    final depthLengths = module.glassDepthSegmentLengthsMm.isEmpty
        ? [module.glassLengthMm]
        : module.glassDepthSegmentLengthsMm;
    final acrossWidth = math.max(
      1,
      (module.glassCount / math.max(1, depthLengths.length)).round(),
    ).toInt();
    final sheetLengths = <int>[
      for (final length in depthLengths)
        for (var i = 0; i < acrossWidth; i++) length,
    ];
    final rawTotal = sheetLengths.fold<double>(
      0,
      (sum, length) =>
          sum + (module.glassWidthMm / 1000) * (length / 1000),
    );
    if (rawTotal <= 0) return module.glassAreaM2 * quantity / module.glassCount;
    final rawRange = sheetLengths
        .skip(math.max(0, startIndex))
        .take(quantity)
        .fold<double>(
          0,
          (sum, length) =>
              sum + (module.glassWidthMm / 1000) * (length / 1000),
        );
    return module.glassAreaM2 * rawRange / rawTotal;
  }

  void _seedWidth() {
    if (!widget.enabled ||
        (widget.tab.moduleCoveringCode ?? '').isEmpty ||
        widget.tab.moduleMaxGlassFieldWidthMm == _effectiveWidth) {
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      widget.onMaxGlassFieldWidthChanged(_effectiveWidth);
    });
  }

  void _normalizeAllocations() {
    final module = widget.calculatedModule;
    if (module == null) return;
    final current = widget.tab.moduleCoveringAllocations;
    final effective = _effectiveAllocations(module);
    final changed = current.length != effective.length ||
        List<bool>.generate(
          math.min(current.length, effective.length).toInt(),
          (index) => current[index].quantity != effective[index].quantity,
        ).any((value) => value);
    if (!changed) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      widget.onNormalizeAllocations(module.glassCount);
    });
  }

  void _onCoveringChanged(String? value) {
    widget.onCoveringChanged(value);
    if ((value ?? '').trim().isEmpty) {
      _maxWidth.clear();
      setState(() => _errorText = null);
      widget.onMaxGlassFieldWidthChanged(null);
      return;
    }
    final maximum = _maximumWidthForCodes([
      value,
      ...widget.tab.moduleCoveringAllocations
          .map((allocation) => allocation.coveringCode),
    ]);
    final target = math.min(
      widget.tab.moduleMaxGlassFieldWidthMm ?? _defaultWidth,
      maximum,
    ).toInt();
    _maxWidth.text = target.toString();
    setState(() => _errorText = null);
    widget.onMaxGlassFieldWidthChanged(target);
  }

  void _onWidthChanged(String value) {
    final error = _validationMessage(value);
    if (_errorText != error) setState(() => _errorText = error);
    final parsed = int.tryParse(value.trim());
    if (error == null && parsed != null && parsed > 0) {
      widget.onMaxGlassFieldWidthChanged(parsed);
    }
  }

  Widget _allocationLine({
    required BuildContext context,
    required RoofModuleCalculation module,
    required String? coveringCode,
    required int quantity,
    required bool primary,
    required List<CalculatorCoveringAllocation> allocations,
    CalculatorCoveringAllocation? allocation,
  }) {
    final primaryQuantity = _primaryQuantity(module, allocations);
    final startIndex = primary
        ? 0
        : primaryQuantity +
            allocations
                .takeWhile(
                  (entry) => entry.allocationId != allocation!.allocationId,
                )
                .fold<int>(0, (sum, entry) => sum + entry.quantity);
    final areaM2 = _areaForGlassRange(module, startIndex, quantity);
    final weightKg = (coveringCode ?? '').trim().isEmpty
        ? 0.0
        : _glassWeightKg(areaM2, coveringCode);
    final otherQuantity = primary
        ? 0
        : allocations
            .where((entry) => entry.allocationId != allocation!.allocationId)
            .fold<int>(0, (sum, entry) => sum + entry.quantity);
    final maximumQuantity = primary
        ? module.glassCount - otherQuantity
        : module.glassCount - 1 - otherQuantity;
    final canSplit = primary && quantity > 1;
    final colorScheme = Theme.of(context).colorScheme;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
      decoration: BoxDecoration(
        color: primary
            ? colorScheme.surfaceContainerHighest.withValues(alpha: 0.28)
            : colorScheme.surfaceContainerHighest.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Expanded(
            child: _DropdownField(
              label: primary
                  ? 'Primary covering / glass type'
                  : 'Covering / glass type',
              value: coveringCode,
              options: widget.options,
              idSelector: (option) => option.code,
              onChanged: primary
                  ? _onCoveringChanged
                  : (value) => widget.onAllocationCoveringChanged(
                        allocation!.allocationId,
                        value,
                      ),
              enabled: widget.enabled,
              emptyLabel: '— Covering not selected —',
            ),
          ),
          const SizedBox(width: 8),
          SizedBox(
            width: 88,
            child: _CoveringQuantityField(
              key: ValueKey(
                primary
                    ? 'covering-primary-quantity-${widget.tab.id}'
                    : 'covering-allocation-quantity-${widget.tab.id}-${allocation!.allocationId}',
              ),
              value: quantity,
              maximum: maximumQuantity,
              enabled: widget.enabled,
              onChanged: primary
                  ? widget.onPrimaryQuantityChanged
                  : (value) => widget.onAllocationQuantityChanged(
                        allocation!.allocationId,
                        value,
                      ),
            ),
          ),
          const SizedBox(width: 8),
          SizedBox(
            width: 112,
            child: _CalculationValueChip(
              label: 'Area',
              value: '${areaM2.toStringAsFixed(2)} m²',
              prominent: false,
            ),
          ),
          const SizedBox(width: 8),
          SizedBox(
            width: 112,
            child: _CalculationValueChip(
              label: 'Weight',
              value: '${weightKg.toStringAsFixed(1)} kg',
              prominent: false,
            ),
          ),
          const SizedBox(width: 4),
          if (primary)
            IconButton.filledTonal(
              onPressed: canSplit ? () => widget.onSplit(1) : null,
              tooltip: canSplit
                  ? 'Add another covering row'
                  : 'No sheets remain available for another row',
              icon: const Icon(Icons.add),
            )
          else
            IconButton(
              onPressed: () => widget.onAllocationRemoved(
                allocation!.allocationId,
              ),
              tooltip: 'Merge these sheets into the primary covering',
              icon: const Icon(Icons.delete_outline),
            ),
        ],
      ),
    );
  }

  int _sheetsPerField(RoofModuleCalculation module) => math.max(
        1,
        module.glassCount ~/ math.max(1, module.glassDepthFieldCount),
      ).toInt();

  List<CalculatorCoveringField> _effectiveFields(
    RoofModuleCalculation module,
  ) {
    final sheetsPerField = _sheetsPerField(module);
    return widget.tab.coveringFieldsFor(
      math.max(1, module.glassDepthFieldCount).toInt(),
      sheetsPerField,
    );
  }

  List<CalculatorCoveringAllocation> _normalizedFieldAllocations(
    CalculatorCoveringField field,
    int sheetsPerField,
  ) {
    var remaining = math.max(0, sheetsPerField - 1).toInt();
    final result = <CalculatorCoveringAllocation>[];
    for (final allocation in field.allocations) {
      if (remaining <= 0) break;
      final quantity = math.min(allocation.quantity, remaining).toInt();
      if (quantity <= 0) continue;
      result.add(allocation.copyWith(quantity: quantity));
      remaining -= quantity;
    }
    return result;
  }

  double _fieldAreaM2(
    RoofModuleCalculation module,
    int fieldIndex,
  ) {
    final lengths = module.glassDepthSegmentLengthsMm.isEmpty
        ? [module.glassLengthMm]
        : module.glassDepthSegmentLengthsMm;
    final safeIndex = (fieldIndex - 1).clamp(0, lengths.length - 1).toInt();
    final totalLength = lengths.fold<int>(0, (sum, value) => sum + value);
    if (totalLength <= 0) {
      return module.glassAreaM2 / math.max(1, module.glassDepthFieldCount);
    }
    return module.glassAreaM2 * lengths[safeIndex] / totalLength;
  }

  void _commitFields(
    RoofModuleCalculation module,
    List<CalculatorCoveringField> fields,
  ) {
    widget.onFieldsChanged(fields, _sheetsPerField(module));
  }

  void _setFieldCovering(
    RoofModuleCalculation module,
    List<CalculatorCoveringField> fields,
    int fieldIndex,
    String? value,
  ) {
    final normalized = value?.trim();
    final next = [
      for (final field in fields)
        if (field.fieldIndex == fieldIndex)
          field.copyWith(
            coveringCode: normalized,
            clearCoveringCode: normalized == null || normalized.isEmpty,
          )
        else
          field,
    ];
    _commitFields(module, next);
  }

  void _addFieldAllocation(
    RoofModuleCalculation module,
    List<CalculatorCoveringField> fields,
    int fieldIndex,
  ) {
    final sheetsPerField = _sheetsPerField(module);
    final next = <CalculatorCoveringField>[];
    for (final field in fields) {
      if (field.fieldIndex != fieldIndex) {
        next.add(field);
        continue;
      }
      final allocations = _normalizedFieldAllocations(field, sheetsPerField);
      final primaryQuantity = sheetsPerField -
          allocations.fold<int>(0, (sum, allocation) => sum + allocation.quantity);
      if (primaryQuantity <= 1) {
        next.add(field.copyWith(allocations: allocations));
        continue;
      }
      final usedIds = allocations.map((entry) => entry.allocationId).toSet();
      var sequence = 1;
      while (usedIds.contains('field-$fieldIndex-split-$sequence')) {
        sequence += 1;
      }
      next.add(
        field.copyWith(
          allocations: [
            ...allocations,
            CalculatorCoveringAllocation(
              allocationId: 'field-$fieldIndex-split-$sequence',
              coveringCode: field.coveringCode,
              quantity: 1,
            ),
          ],
        ),
      );
    }
    _commitFields(module, next);
  }

  void _setFieldAllocationType(
    RoofModuleCalculation module,
    List<CalculatorCoveringField> fields,
    int fieldIndex,
    String allocationId,
    String? value,
  ) {
    final normalized = value?.trim();
    final next = [
      for (final field in fields)
        if (field.fieldIndex == fieldIndex)
          field.copyWith(
            allocations: [
              for (final allocation in field.allocations)
                if (allocation.allocationId == allocationId)
                  allocation.copyWith(
                    coveringCode: normalized,
                    clearCoveringCode:
                        normalized == null || normalized.isEmpty,
                  )
                else
                  allocation,
            ],
          )
        else
          field,
    ];
    _commitFields(module, next);
  }

  void _setFieldAllocationQuantity(
    RoofModuleCalculation module,
    List<CalculatorCoveringField> fields,
    int fieldIndex,
    String allocationId,
    int quantity,
  ) {
    final sheetsPerField = _sheetsPerField(module);
    final next = <CalculatorCoveringField>[];
    for (final field in fields) {
      if (field.fieldIndex != fieldIndex) {
        next.add(field);
        continue;
      }
      final current = _normalizedFieldAllocations(field, sheetsPerField);
      final otherQuantity = current
          .where((entry) => entry.allocationId != allocationId)
          .fold<int>(0, (sum, entry) => sum + entry.quantity);
      final available = math.max(1, sheetsPerField - 1 - otherQuantity).toInt();
      next.add(
        field.copyWith(
          allocations: [
            for (final allocation in current)
              if (allocation.allocationId == allocationId)
                allocation.copyWith(quantity: quantity.clamp(1, available).toInt())
              else
                allocation,
          ],
        ),
      );
    }
    _commitFields(module, next);
  }

  void _setFieldPrimaryQuantity(
    RoofModuleCalculation module,
    List<CalculatorCoveringField> fields,
    int fieldIndex,
    int quantity,
  ) {
    final sheetsPerField = _sheetsPerField(module);
    final normalizedPrimary = quantity.clamp(1, sheetsPerField).toInt();
    var remainingSecondary = sheetsPerField - normalizedPrimary;
    final next = <CalculatorCoveringField>[];
    for (final field in fields) {
      if (field.fieldIndex != fieldIndex) {
        next.add(field);
        continue;
      }
      final allocations = <CalculatorCoveringAllocation>[];
      for (final allocation in field.allocations) {
        if (remainingSecondary <= 0) break;
        final accepted = math.min(allocation.quantity, remainingSecondary).toInt();
        allocations.add(allocation.copyWith(quantity: accepted));
        remainingSecondary -= accepted;
      }
      if (remainingSecondary > 0) {
        if (allocations.isNotEmpty) {
          final last = allocations.length - 1;
          allocations[last] = allocations[last].copyWith(
            quantity: allocations[last].quantity + remainingSecondary,
          );
        } else {
          allocations.add(
            CalculatorCoveringAllocation(
              allocationId: 'field-$fieldIndex-split-1',
              coveringCode: field.coveringCode,
              quantity: remainingSecondary,
            ),
          );
        }
      }
      next.add(field.copyWith(allocations: allocations));
    }
    _commitFields(module, next);
  }

  void _removeFieldAllocation(
    RoofModuleCalculation module,
    List<CalculatorCoveringField> fields,
    int fieldIndex,
    String allocationId,
  ) {
    final next = [
      for (final field in fields)
        if (field.fieldIndex == fieldIndex)
          field.copyWith(
            allocations: field.allocations
                .where((entry) => entry.allocationId != allocationId)
                .toList(growable: false),
          )
        else
          field,
    ];
    _commitFields(module, next);
  }

  Widget _fieldAllocationLine({
    required BuildContext context,
    required RoofModuleCalculation module,
    required List<CalculatorCoveringField> fields,
    required CalculatorCoveringField field,
    required String? coveringCode,
    required int quantity,
    required bool primary,
    CalculatorCoveringAllocation? allocation,
  }) {
    final sheetsPerField = _sheetsPerField(module);
    final allocations = _normalizedFieldAllocations(field, sheetsPerField);
    final fieldArea = _fieldAreaM2(module, field.fieldIndex);
    final areaM2 = fieldArea * quantity / sheetsPerField;
    final weightKg = (coveringCode ?? '').trim().isEmpty
        ? 0.0
        : _glassWeightKg(areaM2, coveringCode);
    final otherQuantity = primary
        ? allocations.fold<int>(0, (sum, entry) => sum + entry.quantity)
        : allocations
            .where((entry) => entry.allocationId != allocation!.allocationId)
            .fold<int>(0, (sum, entry) => sum + entry.quantity);
    final maximumQuantity = primary
        ? sheetsPerField - otherQuantity
        : sheetsPerField - 1 - otherQuantity;
    final canSplit = primary && quantity > 1;
    final colorScheme = Theme.of(context).colorScheme;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
      decoration: BoxDecoration(
        color: primary
            ? colorScheme.surfaceContainerHighest.withValues(alpha: 0.28)
            : colorScheme.surfaceContainerHighest.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Expanded(
            child: _DropdownField(
              label: primary
                  ? 'Primary covering / glass type'
                  : 'Covering / glass type',
              value: coveringCode,
              options: widget.options,
              idSelector: (option) => option.code,
              onChanged: primary
                  ? (value) => _setFieldCovering(
                        module,
                        fields,
                        field.fieldIndex,
                        value,
                      )
                  : (value) => _setFieldAllocationType(
                        module,
                        fields,
                        field.fieldIndex,
                        allocation!.allocationId,
                        value,
                      ),
              enabled: widget.enabled,
              emptyLabel: '— Covering not selected —',
            ),
          ),
          const SizedBox(width: 8),
          SizedBox(
            width: 88,
            child: _CoveringQuantityField(
              key: ValueKey(
                primary
                    ? 'covering-field-${field.fieldIndex}-primary-${widget.tab.id}'
                    : 'covering-field-${field.fieldIndex}-${allocation!.allocationId}-${widget.tab.id}',
              ),
              value: quantity,
              maximum: math.max(1, maximumQuantity).toInt(),
              enabled: widget.enabled,
              onChanged: primary
                  ? (value) => _setFieldPrimaryQuantity(
                        module,
                        fields,
                        field.fieldIndex,
                        value,
                      )
                  : (value) => _setFieldAllocationQuantity(
                        module,
                        fields,
                        field.fieldIndex,
                        allocation!.allocationId,
                        value,
                      ),
            ),
          ),
          const SizedBox(width: 8),
          SizedBox(
            width: 112,
            child: _CalculationValueChip(
              label: 'Area',
              value: '${areaM2.toStringAsFixed(2)} m²',
              prominent: false,
            ),
          ),
          const SizedBox(width: 8),
          SizedBox(
            width: 112,
            child: _CalculationValueChip(
              label: 'Weight',
              value: '${weightKg.toStringAsFixed(1)} kg',
              prominent: false,
            ),
          ),
          const SizedBox(width: 4),
          if (primary)
            IconButton.filledTonal(
              onPressed: canSplit
                  ? () => _addFieldAllocation(
                        module,
                        fields,
                        field.fieldIndex,
                      )
                  : null,
              tooltip: canSplit
                  ? 'Add another covering row in this glass field'
                  : 'No sheets remain available for another row',
              icon: const Icon(Icons.add),
            )
          else
            IconButton(
              onPressed: () => _removeFieldAllocation(
                module,
                fields,
                field.fieldIndex,
                allocation!.allocationId,
              ),
              tooltip: 'Merge these sheets into the primary covering',
              icon: const Icon(Icons.delete_outline),
            ),
        ],
      ),
    );
  }

  Widget _glassFieldEditors(
    BuildContext context,
    RoofModuleCalculation module,
    List<CalculatorCoveringField> fields,
  ) {
    final sheetsPerField = _sheetsPerField(module);
    final lengths = module.glassDepthSegmentLengthsMm.isEmpty
        ? [module.glassLengthMm]
        : module.glassDepthSegmentLengthsMm;
    final colorScheme = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var index = 0; index < fields.length; index++) ...[
          if (index > 0) const SizedBox(height: 8),
          Builder(
            builder: (context) {
              final field = fields[index];
              final allocations = _normalizedFieldAllocations(field, sheetsPerField);
              final primaryQuantity = sheetsPerField -
                  allocations.fold<int>(0, (sum, entry) => sum + entry.quantity);
              final fieldLength = lengths[index.clamp(0, lengths.length - 1).toInt()];
              return GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => widget.onFieldFocus(field.fieldIndex),
                child: Container(
                  padding: const EdgeInsets.all(9),
                  decoration: BoxDecoration(
                    border: Border.all(
                      color: colorScheme.outlineVariant.withValues(alpha: 0.65),
                    ),
                    borderRadius: BorderRadius.circular(9),
                    color: colorScheme.surfaceContainerLowest.withValues(alpha: 0.42),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            'Glass field ${field.fieldIndex}',
                            style: Theme.of(context).textTheme.labelLarge?.copyWith(
                                  fontWeight: FontWeight.w800,
                                ),
                          ),
                          _CalculationValueChip(
                            label: 'Final glass size',
                            value:
                                '$sheetsPerField × B: ${module.glassWidthMm} × T: $fieldLength mm',
                            prominent: true,
                            highlighted: true,
                          ),
                          _CalculationValueChip(
                            label: 'Field area',
                            value:
                                '${_fieldAreaM2(module, field.fieldIndex).toStringAsFixed(2)} m²',
                            prominent: false,
                          ),
                        ],
                      ),
                      const SizedBox(height: 7),
                      _fieldAllocationLine(
                        context: context,
                        module: module,
                        fields: fields,
                        field: field,
                        coveringCode: field.coveringCode,
                        quantity: primaryQuantity,
                        primary: true,
                      ),
                      for (final allocation in allocations) ...[
                        const SizedBox(height: 6),
                        _fieldAllocationLine(
                          context: context,
                          module: module,
                          fields: fields,
                          field: field,
                          coveringCode: allocation.coveringCode,
                          quantity: allocation.quantity,
                          primary: false,
                          allocation: allocation,
                        ),
                      ],
                    ],
                  ),
                ),
              );
            },
          ),
        ],
      ],
    );
  }

  @override
  void dispose() {
    _maxWidth.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final module = widget.calculatedModule;
    final fieldMode = module != null && module.glassDepthFieldCount > 1;
    final fields = module == null
        ? const <CalculatorCoveringField>[]
        : _effectiveFields(module);
    final coveringCode = fieldMode && fields.isNotEmpty
        ? fields.first.coveringCode
        : widget.tab.moduleCoveringCode;
    final hasCovering = widget.enabled && (
        fieldMode
            ? fields.any((field) => (field.coveringCode ?? '').trim().isNotEmpty)
            : (coveringCode ?? '').trim().isNotEmpty);
    final colorScheme = Theme.of(context).colorScheme;
    final role = widget.tab.moduleRole.isEmpty
        ? 'module_${widget.tabIndex + 1}'
        : widget.tab.moduleRole;
    final allocations = module == null || fieldMode
        ? const <CalculatorCoveringAllocation>[]
        : _effectiveAllocations(module);
    final primaryQuantity =
        module == null || fieldMode ? 0 : _primaryQuantity(module, allocations);
    var totalWeight = 0.0;
    if (module != null) {
      if (fieldMode) {
        final sheetsPerField = _sheetsPerField(module);
        for (final field in fields) {
          final fieldAllocations = _normalizedFieldAllocations(field, sheetsPerField);
          final fieldPrimaryQuantity = sheetsPerField - fieldAllocations.fold<int>(
            0,
            (sum, allocation) => sum + allocation.quantity,
          );
          final fieldArea = _fieldAreaM2(module, field.fieldIndex);
          if (fieldPrimaryQuantity > 0 &&
              (field.coveringCode ?? '').trim().isNotEmpty) {
            totalWeight += _glassWeightKg(
              fieldArea * fieldPrimaryQuantity / sheetsPerField,
              field.coveringCode,
            );
          }
          for (final allocation in fieldAllocations) {
            if ((allocation.coveringCode ?? '').trim().isEmpty) continue;
            totalWeight += _glassWeightKg(
              fieldArea * allocation.quantity / sheetsPerField,
              allocation.coveringCode,
            );
          }
        }
      } else {
        if (primaryQuantity > 0 &&
            (coveringCode ?? '').trim().isNotEmpty) {
          totalWeight += _glassWeightKg(
            _areaForGlassRange(module, 0, primaryQuantity),
            coveringCode,
          );
        }
        var allocationStartIndex = primaryQuantity;
        for (final allocation in allocations) {
          if ((allocation.coveringCode ?? '').trim().isNotEmpty) {
            totalWeight += _glassWeightKg(
              _areaForGlassRange(
                module,
                allocationStartIndex,
                allocation.quantity,
              ),
              allocation.coveringCode,
            );
          }
          allocationStartIndex += allocation.quantity;
        }
      }
    }

    final maxWidthEnabled = hasCovering && (fieldMode
        ? fields.every((field) => field.allocations.isEmpty)
        : allocations.isEmpty);

    Widget maxWidthField() => Padding(
          padding: const EdgeInsets.symmetric(vertical: 7),
          child: TextFormField(
            controller: _maxWidth,
            enabled: maxWidthEnabled,
            keyboardType: TextInputType.number,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            decoration: InputDecoration(
              labelText: 'Max glass field width',
              suffixText: 'mm',
              helperText: hasCovering ? 'Maximum: $_maximumWidth mm' : null,
              errorText: _errorText,
            ),
            onChanged: _onWidthChanged,
          ),
        );

    Widget allocationRows() {
      if (module != null && fieldMode) {
        return _glassFieldEditors(context, module, fields);
      }
      if (module == null) {
        return _DropdownField(
          label: 'Primary covering / glass type',
          value: coveringCode,
          options: widget.options,
          idSelector: (option) => option.code,
          onChanged: _onCoveringChanged,
          enabled: widget.enabled,
          emptyLabel: '— Covering not selected —',
        );
      }
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _allocationLine(
            context: context,
            module: module,
            coveringCode: coveringCode,
            quantity: primaryQuantity,
            primary: true,
            allocations: allocations,
          ),
          for (final allocation in allocations) ...[
            const SizedBox(height: 6),
            _allocationLine(
              context: context,
              module: module,
              coveringCode: allocation.coveringCode,
              quantity: allocation.quantity,
              primary: false,
              allocations: allocations,
              allocation: allocation,
            ),
          ],
        ],
      );
    }

    return Focus(
      onFocusChange: (hasFocus) {
        if (hasFocus) widget.onFocus();
      },
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(10),
        child: InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: widget.onFocus,
          child: Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: widget.selected
                    ? colorScheme.primary.withValues(alpha: 0.72)
                    : colorScheme.outlineVariant.withValues(alpha: 0.45),
                width: widget.selected ? 1.4 : 1,
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${_moduleDisplayLabel(role, widget.tabIndex + 1)} · '
                  'B: ${widget.tab.moduleWidthMm ?? '—'} x '
                  'T: ${widget.tab.moduleDepthMm ?? '—'} mm',
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                ),
                if (module != null) ...[
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      _CalculationValueChip(
                        label: 'Total sheets',
                        value: '${module.glassCount}',
                        prominent: true,
                      ),
                      _CalculationValueChip(
                        label: 'Sheet size',
                        value: module.glassDepthSegmentLengthsMm.length > 1
                            ? 'B: ${module.glassWidthMm} × T: '
                                '${module.glassDepthSegmentLengthsMm.join(' / ')} mm'
                            : 'B: ${module.glassWidthMm} × T: '
                                '${module.glassLengthMm} mm',
                        prominent: true,
                        highlighted: true,
                      ),
                      _CalculationValueChip(
                        label: 'Total area',
                        value: '${module.glassAreaM2.toStringAsFixed(1)} m²',
                        prominent: true,
                      ),
                      _CalculationValueChip(
                        label: 'Total weight',
                        value: '${totalWeight.toStringAsFixed(1)} kg',
                        prominent: true,
                      ),
                      if (module.glassDepthFieldCount > 1)
                        _CalculationValueChip(
                          label: 'Depth fields',
                          value: '${module.glassDepthFieldCount}',
                          prominent: false,
                        ),
                    ],
                  ),
                ],
                const SizedBox(height: 8),
                LayoutBuilder(
                  builder: (context, constraints) {
                    if (constraints.maxWidth < 780) {
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          SizedBox(width: 220, child: maxWidthField()),
                          const SizedBox(height: 8),
                          allocationRows(),
                        ],
                      );
                    }
                    return Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SizedBox(width: 220, child: maxWidthField()),
                        const SizedBox(width: 12),
                        Expanded(child: allocationRows()),
                      ],
                    );
                  },
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _CoveringReferenceParametersCard extends StatelessWidget {
  const _CoveringReferenceParametersCard({
    required this.template,
    required this.options,
    required this.selectedTypeCodes,
  });

  final CalculatorTemplateOption template;
  final List<CalculatorOption> options;
  final Set<String> selectedTypeCodes;

  @override
  Widget build(BuildContext context) {
    final selected = options
        .where((option) => selectedTypeCodes.contains(option.code))
        .toList(growable: false);
    final entries = _coveringTemplateParameterEntries(template);
    final colorScheme = Theme.of(context).colorScheme;

    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: ExpansionTile(
        initiallyExpanded: false,
        leading: Icon(Icons.tune_outlined, size: 19, color: colorScheme.primary),
        title: Text(
          'Covering calculation parameters',
          style: Theme.of(context).textTheme.titleSmall,
        ),
        subtitle: Text(
          selected.isEmpty
              ? 'Select a covering to inspect the values used for its panel calculation.'
              : 'Only the template and reference values used for the selected covering are shown.',
          style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
        ),
        childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        children: [
          if (selected.isEmpty)
            const Align(
              alignment: Alignment.centerLeft,
              child: Text('No covering is selected.'),
            )
          else ...[
            for (var optionIndex = 0; optionIndex < selected.length; optionIndex++) ...[
              _CoveringReferenceGroup(
                option: selected[optionIndex],
                template: template,
              ),
              if (optionIndex < selected.length - 1) const Divider(height: 24),
            ],
            if (entries.isNotEmpty) ...[
              const Divider(height: 28),
              Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  'Shared template values',
                  style: Theme.of(context).textTheme.labelLarge,
                ),
              ),
              const SizedBox(height: 10),
              for (var index = 0; index < entries.length; index++) ...[
                _TemplateConstantRow(entry: entries[index]),
                if (index < entries.length - 1) const Divider(height: 18),
              ],
            ],
          ],
        ],
      ),
    );
  }
}

class _CoveringReferenceGroup extends StatelessWidget {
  const _CoveringReferenceGroup({
    required this.option,
    required this.template,
  });

  final CalculatorOption option;
  final CalculatorTemplateOption template;

  @override
  Widget build(BuildContext context) {
    final metadata = option.raw['metadata_json'];
    final metadataMap = metadata is Map
        ? Map<String, dynamic>.from(metadata)
        : const <String, dynamic>{};
    final thicknessMatch = RegExp(r'(\d+(?:[.,]\d+)?)').firstMatch(option.code);
    final thickness = thicknessMatch?.group(1)?.replaceAll(',', '.');
    final entries = <_TemplateConstantEntry>[
      if (thickness != null)
        _TemplateConstantEntry(
          path: 'covering.thicknessMm',
          value: thickness,
          description: 'Glass thickness used to calculate the covering weight, in millimetres.',
        ),
      _TemplateConstantEntry(
        path: 'covering.maxGlassFieldWidthMm',
        value: '${template.maxGlassFieldWidthFor(option.code)}',
        description: 'Maximum panel width resolved for this covering and used to determine beam and glass-field spacing, in millimetres.',
      ),
      for (final key in const [
        'article_no',
        'color',
        'extra_discount_pct',
        'additional_set_discount_pct',
      ])
        if (metadataMap[key] != null && '${metadataMap[key]}'.trim().isNotEmpty)
          _TemplateConstantEntry(
            path: 'covering.$key',
            value: _templateConstantValue(metadataMap[key]),
            description: _coveringReferenceDescription(key),
          ),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '${option.label} (${option.code})',
          style: Theme.of(context).textTheme.labelLarge,
        ),
        const SizedBox(height: 10),
        for (var index = 0; index < entries.length; index++) ...[
          _TemplateConstantRow(entry: entries[index]),
          if (index < entries.length - 1) const Divider(height: 18),
        ],
      ],
    );
  }
}

List<_TemplateConstantEntry> _coveringTemplateParameterEntries(
  CalculatorTemplateOption template,
) {
  final nested = template.parametersModuleData['tds_glass_params'] ??
      template.parametersModuleData['tdsGlassParams'];
  final moduleParameters = nested is Map
      ? Map<String, dynamic>.from(nested)
      : const <String, dynamic>{};
  Object? valueFor(String camelKey, String snakeKey) =>
      template.roofParameters[camelKey] ??
      template.roofParameters[snakeKey] ??
      moduleParameters[camelKey] ??
      moduleParameters[snakeKey];
  const keys = <(String, String)>[
    ('beamWidthMm', 'beam_width_mm'),
    ('glassOverlapMm', 'glass_overlap_mm'),
    ('defaultMaxGlassFieldWidthMm', 'default_max_glass_field_width_mm'),
    ('glassFrontAddMm', 'glass_front_add_mm'),
    ('glassDepthJointGapMm', 'glass_depth_joint_gap_mm'),
    ('singleGlassFieldMaxBeamLengthMm', 'single_glass_field_max_beam_length_mm'),
    ('wallGutterBlendeClearanceMm', 'wall_gutter_blende_clearance_mm'),
  ];
  return [
    for (final key in keys)
      if (valueFor(key.$1, key.$2) != null)
        _TemplateConstantEntry(
          path: key.$1,
          value: _templateConstantValue(valueFor(key.$1, key.$2)),
          description: _templateConstantDescription(key.$1),
        ),
  ];
}

String _coveringReferenceDescription(String key) {
  switch (key) {
    case 'article_no':
      return 'Catalog article used to price the selected covering.';
    case 'color':
      return 'Reference color assigned to the selected covering.';
    case 'extra_discount_pct':
      return 'Additional covering-specific discount percentage used by pricing.';
    case 'additional_set_discount_pct':
      return 'Additional set discount percentage configured for this covering.';
    default:
      return 'Reference value used for the selected covering.';
  }
}


class _MarkiseStep extends StatelessWidget {
  const _MarkiseStep({
    required this.draft,
    required this.selectedTemplate,
    required this.selectedRoofModel,
    required this.options,
    required this.result,
    required this.notifier,
    required this.onModuleFocusChanged,
  });

  final CalculatorDraft draft;
  final CalculatorTemplateOption? selectedTemplate;
  final CalculatorOption? selectedRoofModel;
  final List<CalculatorOption> options;
  final CalculatorResult? result;
  final CalculatorDraftNotifier notifier;
  final ValueChanged<int?> onModuleFocusChanged;

  @override
  Widget build(BuildContext context) {
    final roofCalculation = calculateRoofGeometryForDraft(
      draft: draft,
      template: selectedTemplate,
      model: selectedRoofModel,
    );
    final selectableOptions = options.where((option) {
      final metadata = _markiseMetadata(option);
      return metadata['roof_segment_selectable'] == true;
    }).toList(growable: false);
    final serverCalculations = <int, Map<String, dynamic>>{
      for (final entry in _markiseResultCalculations(result))
        if (_markiseInt(entry['module_index']) != null)
          _markiseInt(entry['module_index'])!: entry,
    };
    Map<String, dynamic>? serverCalculationFor(RoofModuleCalculation module) {
      final selectedTypeCode = draft.markiseSelections
          .where((entry) => entry.moduleIndex == module.moduleIndex)
          .firstOrNull
          ?.typeCode
          .trim();
      final server = serverCalculations[module.moduleIndex];
      final serverTypeCode = server?['type_code']?.toString().trim() ?? '';
      if (selectedTypeCode == null ||
          selectedTypeCode.isEmpty ||
          server == null ||
          serverTypeCode != selectedTypeCode) {
        return null;
      }
      return server;
    }

    if (!draft.markiseEnabled) {
      return const _HintCard(
        icon: Icons.blinds_outlined,
        title: 'Markise is disabled',
        text: 'Enable Add Markise in Model or Covering → Parameters to configure one awning type per roof segment.',
      );
    }
    if (roofCalculation.modules.isEmpty) {
      return const _HintCard(
        icon: Icons.warning_amber_outlined,
        title: 'Roof geometry is not available',
        text: 'Complete Model and Dimensions before selecting Markise types.',
      );
    }
    if (selectableOptions.isEmpty) {
      return const _ErrorCard(
        title: 'No Markise types configured',
        message: 'Add active values to References → Awning models and mark them as roof_segment_selectable.',
      );
    }

    final splitCount = roofCalculation.modules
        .where((module) =>
            (_markiseInt(serverCalculationFor(module)?['quantity']) ?? 0) > 1)
        .length;
    final totalWeight = roofCalculation.modules.fold<double>(0, (sum, module) {
      final serverWeight = _markiseNumberOrNull(
        serverCalculationFor(module)?['weight_kg'],
      );
      return sum + (serverWeight ?? 0);
    });

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'All Markise quantities, order dimensions, splitting, weight and pricing are calculated only by the server. Select a type and run Calculate to refresh the values.',
        ),
        const SizedBox(height: 12),
        _MarkiseParametersCard(
          excludeFromPrice: draft.markiseExcludeFromPrice,
          onExcludeFromPriceChanged: notifier.setMarkiseExcludeFromPrice,
        ),
        if (splitCount > 0) ...[
          const SizedBox(height: 12),
          const _HintCard(
            icon: Icons.warning_amber_outlined,
            title: 'Achtung: Markise wird geteilt',
            text: 'At least one awning is split into multiple parts. Check that the beam layout is suitable for the split.',
          ),
        ],
        const SizedBox(height: 16),
        Card(
          margin: EdgeInsets.zero,
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Markise Calculation',
                        style: Theme.of(context).textTheme.labelLarge,
                      ),
                    ),
                    _CalculationValueChip(
                      label: 'Markisengewicht',
                      value: '${totalWeight.toStringAsFixed(1)} kg',
                      prominent: true,
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                for (final module in roofCalculation.modules)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: _MarkiseSegmentCard(
                      module: module,
                      options: selectableOptions,
                      selectedTypeCode: draft.markiseSelections
                          .where((entry) => entry.moduleIndex == module.moduleIndex)
                          .firstOrNull
                          ?.typeCode,
                      serverCalculation: serverCalculationFor(module),
                      excludeFromPrice: draft.markiseExcludeFromPrice,
                      onChanged: (value) => notifier.setMarkiseType(
                        moduleIndex: module.moduleIndex,
                        moduleRole: module.role,
                        typeCode: value,
                      ),
                      onFocus: () => onModuleFocusChanged(module.moduleIndex),
                    ),
                  ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),
        _MarkiseReferenceParametersCard(
          options: selectableOptions,
          selectedTypeCodes: draft.markiseSelections
              .map((entry) => entry.typeCode.trim())
              .where((code) => code.isNotEmpty)
              .toSet(),
        ),
      ],
    );
  }
}

class _MarkiseParametersCard extends StatelessWidget {
  const _MarkiseParametersCard({
    required this.excludeFromPrice,
    required this.onExcludeFromPriceChanged,
  });

  final bool excludeFromPrice;
  final ValueChanged<bool> onExcludeFromPriceChanged;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: double.infinity,
      child: Card(
        margin: EdgeInsets.zero,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Parameters', style: Theme.of(context).textTheme.labelLarge),
              const SizedBox(height: 4),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Switch(
                    value: excludeFromPrice,
                    onChanged: onExcludeFromPriceChanged,
                  ),
                  const SizedBox(width: 4),
                  const Text('Exclude Markise from price'),
                ],
              ),
              Text(
                'Order dimensions, matrix price and weight remain calculated; Markise lines are omitted from the final price.',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MarkiseReferenceParametersCard extends StatelessWidget {
  const _MarkiseReferenceParametersCard({
    required this.options,
    required this.selectedTypeCodes,
  });

  final List<CalculatorOption> options;
  final Set<String> selectedTypeCodes;

  @override
  Widget build(BuildContext context) {
    final selected = options
        .where((option) => selectedTypeCodes.contains(option.code))
        .toList(growable: false);
    final colorScheme = Theme.of(context).colorScheme;

    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: ExpansionTile(
        initiallyExpanded: false,
        leading: Icon(Icons.tune_outlined, size: 19, color: colorScheme.primary),
        title: Text(
          'Markise calculation parameters',
          style: Theme.of(context).textTheme.titleSmall,
        ),
        subtitle: Text(
          selected.isEmpty
              ? 'Select a Markise type to inspect the reference values used by its calculation.'
              : 'Reference values used for dimensions, splitting, weight and matrix pricing.',
          style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
        ),
        childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        children: [
          if (selected.isEmpty)
            const Align(
              alignment: Alignment.centerLeft,
              child: Text('No Markise type is selected.'),
            )
          else
            for (var optionIndex = 0; optionIndex < selected.length; optionIndex++) ...[
              _MarkiseReferenceParameterGroup(option: selected[optionIndex]),
              if (optionIndex < selected.length - 1) const Divider(height: 24),
            ],
        ],
      ),
    );
  }
}

class _MarkiseReferenceParameterGroup extends StatelessWidget {
  const _MarkiseReferenceParameterGroup({required this.option});

  final CalculatorOption option;

  @override
  Widget build(BuildContext context) {
    final entries = _markiseReferenceParameterEntries(option);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '${option.label} (${option.code})',
          style: Theme.of(context).textTheme.labelLarge,
        ),
        const SizedBox(height: 10),
        for (var index = 0; index < entries.length; index++) ...[
          _MarkiseReferenceParameterRow(entry: entries[index]),
          if (index < entries.length - 1) const Divider(height: 18),
        ],
      ],
    );
  }
}

class _MarkiseReferenceParameterRow extends StatelessWidget {
  const _MarkiseReferenceParameterRow({required this.entry});

  final _MarkiseReferenceParameterEntry entry;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    return LayoutBuilder(
      builder: (context, constraints) {
        final compact = constraints.maxWidth < 680;
        final name = SelectableText(
          entry.key,
          style: theme.textTheme.bodySmall?.copyWith(
            fontFamily: 'monospace',
            fontWeight: FontWeight.w700,
          ),
        );
        final value = SelectableText(
          entry.value,
          style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600),
        );
        final description = Text(
          entry.description,
          style: theme.textTheme.bodySmall?.copyWith(color: colorScheme.onSurfaceVariant),
        );
        if (compact) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              name,
              const SizedBox(height: 4),
              value,
              const SizedBox(height: 3),
              description,
            ],
          );
        }
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(width: 220, child: name),
            const SizedBox(width: 12),
            SizedBox(width: 145, child: value),
            const SizedBox(width: 12),
            Expanded(child: description),
          ],
        );
      },
    );
  }
}

class _MarkiseReferenceParameterEntry {
  const _MarkiseReferenceParameterEntry({
    required this.key,
    required this.value,
    required this.description,
  });

  final String key;
  final String value;
  final String description;
}

List<_MarkiseReferenceParameterEntry> _markiseReferenceParameterEntries(
  CalculatorOption option,
) {
  final metadata = _markiseMetadata(option);
  const visibleKeys = <String>[
    'mount_type',
    'mount_position',
    'zip_enabled',
    'max_roof_width_mm',
    'max_width_mm',
    'max_order_width_mm',
    'min_depth_mm',
    'max_depth_mm',
    'standard_width_deduction_mm',
    'width_deduction_mm',
    'depth_deduction_mm',
    'weight_per_sqm_kg',
    'average_weight_kg_per_sqm',
    'average_weight_kg',
    'weight_formula',
    'matrix_type_code',
    'price_product_family_code',
  ];
  const descriptions = <String, String>{
    'mount_type': 'Construction or mounting variant defined by the reference entry.',
    'mount_position': 'Position in which this Markise model is mounted on the roof structure.',
    'zip_enabled': 'Indicates whether this Markise model uses ZIP-guided fabric.',
    'max_roof_width_mm': 'Imported reference limit for the supported roof-segment width, in millimetres. It is shown for verification; the current server calculation uses max_width_mm for splitting.',
    'max_width_mm': 'Maximum width of one Markise part; a wider segment is divided into multiple parts, in millimetres.',
    'max_order_width_mm': 'Maximum permissible order width for one produced Markise part, in millimetres.',
    'min_depth_mm': 'Minimum permissible order depth, in millimetres.',
    'max_depth_mm': 'Maximum permissible order depth, in millimetres.',
    'standard_width_deduction_mm': 'Imported baseline deduction retained for reference. The current calculation applies width_deduction_mm directly.',
    'width_deduction_mm': 'Deduction from each calculated Markise part width to obtain its order width, in millimetres.',
    'depth_deduction_mm': 'Deduction from the sloped beam length to obtain the Markise order depth, in millimetres.',
    'weight_per_sqm_kg': 'Weight factor multiplied by the calculated Markise area, in kilograms per square metre.',
    'average_weight_kg_per_sqm': 'Imported compatibility weight factor, in kilograms per square metre. The current calculation reads weight_per_sqm_kg first.',
    'average_weight_kg': 'Legacy fallback interpreted by the current calculation as kilograms per square metre when weight_per_sqm_kg is absent.',
    'weight_formula': 'Reference description of the weight formula used for this Markise model.',
    'matrix_type_code': 'Price-matrix type used to select the matching width/depth price cell.',
    'price_product_family_code': 'Pricing product family used to resolve the applicable Markise matrix.',
  };

  final entries = <_MarkiseReferenceParameterEntry>[];
  for (final key in visibleKeys) {
    if (!metadata.containsKey(key) || metadata[key] == null || '${metadata[key]}'.trim().isEmpty) {
      continue;
    }
    entries.add(
      _MarkiseReferenceParameterEntry(
        key: key,
        value: _templateConstantValue(metadata[key]),
        description: descriptions[key] ?? 'Reference value used by the Markise calculation.',
      ),
    );
  }
  return entries;
}

class _MarkiseSegmentCard extends StatelessWidget {
  const _MarkiseSegmentCard({
    required this.module,
    required this.options,
    required this.selectedTypeCode,
    required this.serverCalculation,
    required this.excludeFromPrice,
    required this.onChanged,
    required this.onFocus,
  });

  final RoofModuleCalculation module;
  final List<CalculatorOption> options;
  final String? selectedTypeCode;
  final Map<String, dynamic>? serverCalculation;
  final bool excludeFromPrice;
  final ValueChanged<String?> onChanged;
  final VoidCallback onFocus;

  @override
  Widget build(BuildContext context) {
    final server = serverCalculation;
    final glassFieldCount = _markiseInt(server?['glass_field_count']);
    final quantity = _markiseInt(server?['quantity']);
    final orderWidthMm = _markiseInt(server?['order_width_mm']);
    final orderDepthMm = _markiseInt(server?['order_depth_mm']);
    final unitPrice = server == null ? null : _markiseNumberOrNull(server['unit_price']);
    final amount = server == null ? null : _markiseNumberOrNull(server['amount']);
    final weightKg = server == null ? null : _markiseNumberOrNull(server['weight_kg']);
    final colorScheme = Theme.of(context).colorScheme;
    return Material(
      color: Colors.transparent,
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: onFocus,
        child: Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: colorScheme.outlineVariant.withValues(alpha: 0.45),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '${_moduleDisplayLabel(module.role, module.moduleIndex)} · '
                'B: ${module.widthMm} x T: ${module.depthMm} mm',
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
              ),
              const SizedBox(height: 10),
              Align(
                alignment: Alignment.centerLeft,
                child: FractionallySizedBox(
                  widthFactor: 0.5,
                  child: _DropdownField(
                    label: 'Markise type',
                    value: selectedTypeCode,
                    options: options,
                    idSelector: (option) => option.code,
                    onChanged: onChanged,
                    emptyLabel: '— Markise not selected —',
                  ),
                ),
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 10,
                runSpacing: 8,
                children: [
                  _CalculationValueChip(
                    label: 'Glasfelder',
                    value: glassFieldCount == null ? 'Calculate' : '$glassFieldCount',
                    prominent: true,
                  ),
                  _CalculationValueChip(
                    label: 'Anzahl',
                    value: quantity == null ? 'Calculate' : '$quantity',
                    prominent: true,
                  ),
                  _CalculationValueChip(
                    label: 'Bestellgröße',
                    value: orderWidthMm == null || orderDepthMm == null
                        ? 'Calculate'
                        : 'B: $orderWidthMm × T: $orderDepthMm mm',
                    prominent: true,
                    highlighted: true,
                  ),
                  _CalculationValueChip(
                    label: 'Weight',
                    value: weightKg == null ? '—' : '${weightKg.toStringAsFixed(1)} kg',
                    prominent: true,
                  ),
                  _CalculationValueChip(
                    label: 'Preis / Stk.',
                    value: unitPrice == null ? 'Calculate' : _moneyFormat.format(unitPrice),
                    prominent: true,
                  ),
                  _CalculationValueChip(
                    label: excludeFromPrice ? 'Gesamt (excluded)' : 'Gesamt',
                    value: amount == null ? 'Calculate' : _moneyFormat.format(amount),
                    prominent: true,
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

Map<String, dynamic> _markiseMetadata(CalculatorOption option) {
  final raw = option.raw['metadata_json'];
  return raw is Map ? Map<String, dynamic>.from(raw) : const {};
}

double? _markiseNumberOrNull(Object? value) {
  if (value == null) return null;
  if (value is num) return value.toDouble();
  return double.tryParse('$value');
}

int? _markiseInt(Object? value) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  return int.tryParse('$value');
}

List<Map<String, dynamic>> _markiseResultCalculations(CalculatorResult? result) {
  final raw = result?.sources['markise'];
  if (raw is! List) return const [];
  return raw.whereType<Map>().map((entry) => Map<String, dynamic>.from(entry)).toList();
}

List<GeometryPreviewMarkiseSegment> _geometryPreviewMarkiseSegments({
  required CalculatorDraft draft,
  required CalculatorContext calculatorContext,
  required RoofGeometryCalculation roofCalculation,
  required CalculatorResult? result,
}) {
  if (!draft.markiseEnabled || roofCalculation.modules.isEmpty) return const [];

  final options = calculatorContext.references['awning_models'] ?? const [];
  final serverByModule = <int, Map<String, dynamic>>{
    for (final entry in _markiseResultCalculations(result))
      if (_markiseInt(entry['module_index']) != null)
        _markiseInt(entry['module_index'])!: entry,
  };
  final segments = <GeometryPreviewMarkiseSegment>[];

  for (final module in roofCalculation.modules) {
    final selection = draft.markiseSelections
        .where((entry) => entry.moduleIndex == module.moduleIndex)
        .firstOrNull;
    if (selection == null || selection.typeCode.trim().isEmpty) continue;

    final option = options
        .where((entry) => entry.code == selection.typeCode)
        .firstOrNull;
    final server = serverByModule[module.moduleIndex];
    final serverTypeCode = server?['type_code']?.toString().trim() ?? '';
    if (serverTypeCode != selection.typeCode.trim()) continue;
    final quantity = _markiseInt(server?['quantity']) ?? 0;
    if (quantity <= 0) continue;

    final serverLabel = server?['type_label']?.toString().trim();
    segments.add(
      GeometryPreviewMarkiseSegment(
        moduleIndex: module.moduleIndex,
        typeLabel: option?.label ??
            (serverLabel?.isNotEmpty == true ? serverLabel! : selection.typeCode),
        quantity: quantity,
      ),
    );
  }

  return segments;
}


class _DeliveryStep extends StatefulWidget {
  const _DeliveryStep({
    required this.draft,
    required this.options,
    required this.standardColorOptions,
    required this.leadTimeOptions,
    required this.useTdsGlassRules,
    required this.onHandoverChanged,
    required this.onCompletionWeekChanged,
    required this.onDeliveryLatestChanged,
  });

  final CalculatorDraft draft;
  final List<CalculatorOption> options;
  final List<CalculatorOption> standardColorOptions;
  final List<CalculatorOption> leadTimeOptions;
  final bool useTdsGlassRules;
  final ValueChanged<String?> onHandoverChanged;
  final ValueChanged<int?> onCompletionWeekChanged;
  final ValueChanged<String?> onDeliveryLatestChanged;

  @override
  State<_DeliveryStep> createState() => _DeliveryStepState();
}

class _DeliveryStepState extends State<_DeliveryStep> {
  static final List<CalculatorOption> _deliveryLatestOptions = [
    const CalculatorOption(
      id: 'nach_vereinbarung',
      code: 'nach_vereinbarung',
      label: 'nach Vereinbarung',
    ),
    for (var week = 1; week <= 60; week++)
      CalculatorOption(
        id: '${week}_kw',
        code: '${week}_kw',
        label: '$week KW',
      ),
  ];

  late final TextEditingController _weekController;
  bool _completionSyncScheduled = false;

  @override
  void initState() {
    super.initState();
    _weekController = TextEditingController(text: widget.draft.completionWeek?.toString() ?? '');
    _scheduleCompletionSync();
  }

  @override
  void didUpdateWidget(covariant _DeliveryStep oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.draft.completionWeek != widget.draft.completionWeek) {
      final text = widget.draft.completionWeek?.toString() ?? '';
      if (_weekController.text != text) _weekController.text = text;
    }
    _scheduleCompletionSync();
  }

  @override
  void dispose() {
    _weekController.dispose();
    super.dispose();
  }

  int? _leadDays(String code) {
    final option = widget.leadTimeOptions
        .where((entry) => entry.code == code)
        .firstOrNull;
    final metadata = option?.raw['metadata_json'];
    if (metadata is! Map) return null;
    final raw = metadata['lead_days'];
    if (raw is num) return raw.round();
    return int.tryParse('${raw ?? ''}');
  }

  bool get _isSpecialColor {
    final selectedColor = _normalizeRalCode(widget.draft.colorCode);
    final standardColors = widget.standardColorOptions
        .map((option) => _normalizeRalCode(option.code))
        .whereType<String>()
        .toSet();
    return selectedColor != null &&
        standardColors.isNotEmpty &&
        !standardColors.contains(selectedColor);
  }

  bool get _hasGlass {
    if (!widget.draft.coveringEnabled) return false;
    if ((widget.draft.coveringCode ?? '').trim().isNotEmpty) return true;
    return widget.draft.setContents.any(
      (tab) => tab.moduleCoveringTypeCodes
          .any((code) => code.trim().isNotEmpty),
    );
  }

  int? get _tdsLeadDays {
    if (_isSpecialColor) return _leadDays('sonder_farbe');
    if (_hasGlass) return _leadDays('glas_8_oder_10');
    return null;
  }

  int? get _tdsCompletionWeek {
    final leadDays = _tdsLeadDays;
    if (leadDays == null) return null;
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    return _mondayWeekNumber(today.add(Duration(days: leadDays)));
  }

  void _scheduleCompletionSync() {
    if (!widget.useTdsGlassRules || _completionSyncScheduled) return;
    _completionSyncScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _completionSyncScheduled = false;
      if (!mounted) return;
      final week = _tdsCompletionWeek;
      final current = widget.draft.completionWeek;
      if (week != null && (current == null || current < week)) {
        widget.onCompletionWeekChanged(week);
      }
    });
  }

  bool _isDeliveryCode(String? code) =>
      (code ?? '').trim().toLowerCase().startsWith('lieferung_');

  Widget _buildManualCompletionWeek() {
    final now = DateTime.now();
    final currentWeek = _isoWeekNumber(now);
    final lastWeek = _isoWeekNumber(DateTime(now.year, 12, 28));
    return SizedBox(
      width: 260,
      child: TextFormField(
        controller: _weekController,
        keyboardType: TextInputType.number,
        inputFormatters: [FilteringTextInputFormatter.digitsOnly],
        decoration: InputDecoration(
          labelText: 'Fertigst. KW',
          suffixText: 'KW',
          helperText: 'Allowed: KW $currentWeek–$lastWeek (${now.year})',
          border: const OutlineInputBorder(),
          isDense: true,
        ),
        autovalidateMode: AutovalidateMode.onUserInteraction,
        validator: (value) {
          if (value == null || value.trim().isEmpty) return null;
          final week = int.tryParse(value);
          if (week == null || week < currentWeek || week > lastWeek) {
            return 'Enter a week from $currentWeek to $lastWeek';
          }
          return null;
        },
        onChanged: (value) {
          final week = int.tryParse(value);
          widget.onCompletionWeekChanged(
            week != null && week >= currentWeek && week <= lastWeek
                ? week
                : null,
          );
        },
      ),
    );
  }

  Widget _buildTdsCompletionWeek() {
    final leadDays = _tdsLeadDays;
    final automaticWeek = _tdsCompletionWeek;
    final source = _isSpecialColor
        ? 'Sonder Farbe'
        : _hasGlass
            ? 'Glas 8 oder 10'
            : null;
    final now = DateTime.now();
    final currentWeek = _isoWeekNumber(now);
    final lastWeek = _isoWeekNumber(DateTime(now.year, 12, 28));
    final minimumWeek = automaticWeek != null && automaticWeek >= currentWeek
        ? automaticWeek
        : currentWeek;

    return SizedBox(
      width: 300,
      child: TextFormField(
        controller: _weekController,
        keyboardType: TextInputType.number,
        inputFormatters: [FilteringTextInputFormatter.digitsOnly],
        decoration: InputDecoration(
          labelText: 'Fertigst. KW',
          suffixText: 'KW',
          helperText: leadDays == null || source == null
              ? 'Allowed: KW $currentWeek–$lastWeek (${now.year})'
              : 'Minimum: KW $minimumWeek · today + $leadDays days ($source)',
          border: const OutlineInputBorder(),
          isDense: true,
        ),
        autovalidateMode: AutovalidateMode.onUserInteraction,
        validator: (value) {
          if (value == null || value.trim().isEmpty) return null;
          final week = int.tryParse(value);
          if (week == null || week < currentWeek || week > lastWeek) {
            return 'Enter a week from $currentWeek to $lastWeek';
          }
          if (automaticWeek != null && automaticWeek >= currentWeek && week < automaticWeek) {
            return 'Enter KW $automaticWeek or later';
          }
          return null;
        },
        onChanged: (value) {
          if (value.trim().isEmpty) {
            widget.onCompletionWeekChanged(null);
            return;
          }
          final week = int.tryParse(value);
          if (week == null || week < currentWeek || week > lastWeek) return;
          if (automaticWeek != null && automaticWeek >= currentWeek && week < automaticWeek) return;
          widget.onCompletionWeekChanged(week);
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDelivery = _isDeliveryCode(widget.draft.handoverTypeCode);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Delivery / handover', style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 8),
        Text(
          widget.useTdsGlassRules
              ? 'Delivery type and TDS Glas delivery dates are stored with the calculation and quote.'
              : 'Delivery type and planned completion week are stored with the calculation and quote.',
        ),
        const SizedBox(height: 20),
        _DropdownField(
          label: 'Delivery / handover',
          value: widget.draft.handoverTypeCode,
          options: widget.options,
          idSelector: (option) => option.code,
          onChanged: (value) {
            widget.onHandoverChanged(value);
            if (!_isDeliveryCode(value)) {
              widget.onDeliveryLatestChanged(null);
            }
          },
          emptyLabel: '— Delivery not selected —',
        ),
        const SizedBox(height: 16),
        widget.useTdsGlassRules
            ? _buildTdsCompletionWeek()
            : _buildManualCompletionWeek(),
        if ((widget.useTdsGlassRules || widget.draft.isEinzelteile) && isDelivery) ...[
          const SizedBox(height: 16),
          SizedBox(
            width: 300,
            child: _DropdownField(
              label: 'Lieferung bis spätestens',
              value: widget.draft.deliveryLatestCode,
              options: _deliveryLatestOptions,
              idSelector: (option) => option.code,
              onChanged: widget.onDeliveryLatestChanged,
              emptyLabel: '— Not selected —',
            ),
          ),
        ],
      ],
    );
  }
}

int _mondayWeekNumber(DateTime value) {
  final day = DateTime(value.year, value.month, value.day);
  final jan1 = DateTime(day.year, 1, 1);
  final week1Start = jan1.subtract(Duration(days: jan1.weekday - DateTime.monday));
  return day.difference(week1Start).inDays ~/ 7 + 1;
}

String? _deliveryLatestLabel(String? code) {
  final normalized = (code ?? '').trim().toLowerCase();
  if (normalized.isEmpty) return null;
  if (normalized == 'nach_vereinbarung') return 'nach Vereinbarung';
  final match = RegExp(r'^(\d{1,2})_kw$').firstMatch(normalized);
  if (match == null) return code;
  return '${match.group(1)} KW';
}


class _ColorStep extends StatefulWidget {
  const _ColorStep({
    required this.contextData,
    required this.draft,
    required this.notifier,
  });

  final CalculatorContext contextData;
  final CalculatorDraft draft;
  final CalculatorDraftNotifier notifier;

  @override
  State<_ColorStep> createState() => _ColorStepState();
}

class _ColorStepState extends State<_ColorStep> {
  late final TextEditingController _customRalController;
  late final TextEditingController _productionColorCodeController;
  var _customRalMode = false;

  @override
  void initState() {
    super.initState();
    _customRalController = TextEditingController(text: _initialCustomRalCode());
    _customRalMode = _customRalController.text.isNotEmpty;
    _productionColorCodeController = TextEditingController(
      text: _productionColorCodeText(),
    );
    _syncStandardProductionColorCode();
    _syncSourceProfileColorCode();
  }

  @override
  void didUpdateWidget(covariant _ColorStep oldWidget) {
    super.didUpdateWidget(oldWidget);
    final rawSelectedColor = widget.draft.colorCode;
    final selectedCode = _normalizeRalCode(rawSelectedColor);
    final isStandard = selectedCode != null && _standardColorCodes.contains(selectedCode);
    final nextText = isStandard || rawSelectedColor?.trim().isEmpty != false
        ? ''
        : rawSelectedColor!;
    if (isStandard) _customRalMode = false;
    if (nextText != _customRalController.text && (nextText.isNotEmpty || isStandard)) {
      _customRalController.value = TextEditingValue(
        text: nextText,
        selection: TextSelection.collapsed(offset: nextText.length),
      );
    }
    if (nextText.isNotEmpty && !_customRalMode) {
      _customRalMode = true;
    }
    _setControllerText(
      _productionColorCodeController,
      _productionColorCodeText(),
    );
    _syncStandardProductionColorCode();
    _syncSourceProfileColorCode();
  }

  @override
  void dispose() {
    _customRalController.dispose();
    _productionColorCodeController.dispose();
    super.dispose();
  }

  List<CalculatorOption> get _standardColorOptions => widget.contextData.references['colors'] ?? const [];
  List<CalculatorOption> get _ralColorOptions => widget.contextData.references['ral_colors'] ?? const [];

  CalculatorTemplateOption? get _selectedTemplate {
    final templateId = widget.draft.templateId?.trim();
    if (templateId == null || templateId.isEmpty) return null;
    for (final template in widget.contextData.templates) {
      if (template.id == templateId) return template;
    }
    return null;
  }

  bool get _sourceProfileColorEnabled =>
      _selectedTemplate?.code.trim().toLowerCase() == 'tds_glas';

  List<CalculatorOption> get _sourceProfileColorOptions {
    final options = [..._standardColorOptions];
    if (!options.any((option) => _normalizeRalCode(option.code) == _uncoatedProfileColorCode)) {
      options.add(const CalculatorOption(
        id: _uncoatedProfileColorCode,
        code: _uncoatedProfileColorCode,
        label: 'Uncoated / blank aluminium',
      ));
    }
    return options;
  }

  Set<String> get _standardColorCodes => _standardColorOptions
      .map((entry) => _normalizeRalCode(entry.code))
      .whereType<String>()
      .toSet();

  String _initialCustomRalCode() {
    final rawSelectedColor = widget.draft.colorCode;
    if (rawSelectedColor == null || rawSelectedColor.trim().isEmpty) return '';
    final selectedCode = _normalizeRalCode(rawSelectedColor);
    if (selectedCode != null && _standardColorCodes.contains(selectedCode)) return '';
    return rawSelectedColor;
  }

  bool _isRalColorCode(String? rawCode) {
    final code = _normalizeRalCode(rawCode);
    if (code == null) return false;
    return [..._standardColorOptions, ..._ralColorOptions].any(
      (option) => _normalizeRalCode(option.code) == code,
    );
  }

  String? _customColorValue(String? value) {
    if (value == null || value.trim().isEmpty) return null;
    final ralCode = _normalizeRalCode(value);
    return _isRalColorCode(ralCode) ? ralCode : value;
  }

  String? _standardProductionColorCode(String? rawColorCode) {
    final colorCode = _normalizeRalCode(rawColorCode);
    if (colorCode == null) return null;

    for (final option in _standardColorOptions) {
      if (_normalizeRalCode(option.code) != colorCode) continue;
      final metadata = option.raw['metadata_json'];
      if (metadata is Map) return _stringFromRaw(metadata['legacy_ref']);
      return null;
    }
    return null;
  }

  String _productionColorCodeText() {
    final selectedCode = _normalizeRalCode(widget.draft.colorCode);
    if (selectedCode == null) {
      return _customRalMode ? widget.draft.productionColorCode ?? '' : '';
    }
    if (_standardColorCodes.contains(selectedCode)) {
      return _standardProductionColorCode(selectedCode) ?? '';
    }
    return widget.draft.productionColorCode ?? '';
  }

  String? get _sourceProfileColorDefaultCode {
    final moduleData = _selectedTemplate?.parametersModuleData ?? const <String, dynamic>{};
    final nested = moduleData['tds_glass_params'] ?? moduleData['tdsGlassParams'];
    final params = nested is Map
        ? Map<String, dynamic>.from(nested)
        : moduleData;
    final configured = _normalizeRalCode(
      _stringFromRaw(
        params['specialColorSourceProfileColorDefaultCode'] ??
            params['special_color_source_profile_color_default_code'],
      ),
    );
    final allowed = _sourceProfileColorOptions
        .map((option) => _normalizeRalCode(option.code))
        .whereType<String>()
        .toSet();
    if (configured != null && allowed.contains(configured)) return configured;
    if (allowed.contains('9010')) return '9010';
    return _sourceProfileColorOptions.isEmpty
        ? null
        : _normalizeRalCode(_sourceProfileColorOptions.first.code);
  }

  String? get _sourceProfileColorValue {
    final current = _normalizeRalCode(widget.draft.sourceProfileColorCode);
    final allowed = _sourceProfileColorOptions
        .map((option) => _normalizeRalCode(option.code))
        .whereType<String>()
        .toSet();
    if (current != null && allowed.contains(current)) return current;
    return _sourceProfileColorDefaultCode;
  }

  void _setControllerText(
    TextEditingController controller,
    String value,
  ) {
    if (controller.text == value) return;
    controller.value = TextEditingValue(
      text: value,
      selection: TextSelection.collapsed(offset: value.length),
    );
  }

  void _syncStandardProductionColorCode() {
    final selectedCode = _normalizeRalCode(widget.draft.colorCode);
    if (selectedCode == null || !_standardColorCodes.contains(selectedCode)) return;
    final expected = _standardProductionColorCode(selectedCode);
    if (_stringFromRaw(widget.draft.productionColorCode) == expected) return;

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final currentCode = _normalizeRalCode(widget.draft.colorCode);
      if (currentCode != selectedCode || !_standardColorCodes.contains(currentCode)) return;
      widget.notifier.setProductionColorCode(
        _standardProductionColorCode(currentCode),
      );
    });
  }

  void _syncSourceProfileColorCode() {
    final selectedCode = _normalizeRalCode(widget.draft.colorCode);
    final customSelected = _sourceProfileColorEnabled &&
        selectedCode != null &&
        !_standardColorCodes.contains(selectedCode);
    final expected = customSelected ? _sourceProfileColorValue : null;
    final current = _normalizeRalCode(widget.draft.sourceProfileColorCode);
    if (current == expected) return;

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final currentSelectedCode = _normalizeRalCode(widget.draft.colorCode);
      final stillCustom = _sourceProfileColorEnabled &&
          currentSelectedCode != null &&
          !_standardColorCodes.contains(currentSelectedCode);
      widget.notifier.setSourceProfileColorCode(
        stillCustom ? _sourceProfileColorValue : null,
      );
    });
  }

  void _setProductionColorCode(String? value) {
    final normalized = _stringFromRaw(value);
    _setControllerText(_productionColorCodeController, normalized ?? '');
    widget.notifier.setProductionColorCode(normalized);
  }

  void _setColor(String? value, {required bool custom}) {
    final colorValue = custom ? _customColorValue(value) : _normalizeRalCode(value);
    widget.notifier.setColor(colorValue);
    if (!custom) {
      _setProductionColorCode(_standardProductionColorCode(colorValue));
      widget.notifier.setSourceProfileColorCode(null);
    } else if (_sourceProfileColorEnabled &&
        (widget.draft.sourceProfileColorCode ?? '').trim().isEmpty) {
      widget.notifier.setSourceProfileColorCode(_sourceProfileColorDefaultCode);
    }
  }

  void _selectCustomColor() {
    final selectedCode = _normalizeRalCode(widget.draft.colorCode);
    final wasCustom = _customRalMode ||
        (selectedCode != null && !_standardColorCodes.contains(selectedCode));
    setState(() {
      _customRalMode = true;
    });
    if (!wasCustom) {
      _setProductionColorCode(null);
      if (_sourceProfileColorEnabled) {
        widget.notifier.setSourceProfileColorCode(_sourceProfileColorDefaultCode);
      }
    }

    final existing = _customRalController.text;
    final normalizedExisting = _normalizeRalCode(existing);
    if (normalizedExisting != null && !_standardColorCodes.contains(normalizedExisting)) {
      _setColor(existing, custom: true);
    } else if (selectedCode != null && _standardColorCodes.contains(selectedCode)) {
      widget.notifier.setColor(null);
    }
  }

  Color? _colorForCode(String? rawCode) {
    final code = _normalizeRalCode(rawCode);
    if (code == null) return null;

    CalculatorOption? match;
    for (final option in [..._standardColorOptions, ..._ralColorOptions]) {
      if (_normalizeRalCode(option.code) == code) {
        match = option;
        break;
      }
    }

    return _colorFromHex(_stringFromRaw(match?.raw['color_hex'] ?? match?.raw['colorHex'] ?? match?.raw['metadata_json']?['color_hex']));
  }

  String _labelForCode(String rawCode) {
    final code = _normalizeRalCode(rawCode);
    if (code != null) {
      for (final option in [..._standardColorOptions, ..._ralColorOptions]) {
        if (_normalizeRalCode(option.code) == code) return option.label;
      }
      if (_isRalColorCode(code)) return 'RAL $code';
    }
    return rawCode.trim();
  }

  @override
  Widget build(BuildContext context) {
    final rawSelectedColor = widget.draft.colorCode;
    final selectedCode = _normalizeRalCode(rawSelectedColor);
    final hasSelectedColor = rawSelectedColor?.trim().isNotEmpty == true;
    final isStandardSelected = selectedCode != null && _standardColorCodes.contains(selectedCode);
    final customSelected = hasSelectedColor && !isStandardSelected;
    final customMode = _customRalMode || customSelected;
    final customIsRal = customSelected && _isRalColorCode(rawSelectedColor);
    final dropdownOptions = [
      ..._standardColorOptions,
      const CalculatorOption(id: _customRalOptionCode, code: _customRalOptionCode, label: 'Specify a custom color'),
    ];
    final dropdownValue = customMode ? _customRalOptionCode : selectedCode;
    final customColor = _colorForCode(selectedCode);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Frame color', style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 8),
        Text(
          'Standard colors are loaded from the Colors reference domain. For a non-standard RAL or other custom color, the surcharge is calculated from the coated linear metres of aluminium profiles.',
          style: Theme.of(context).textTheme.bodyMedium,
        ),
        const SizedBox(height: 20),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: _DropdownField(
                label: 'Frame color',
                value: dropdownValue,
                options: dropdownOptions,
                idSelector: (option) => option.code,
                onChanged: (next) {
                  if (next == _customRalOptionCode) {
                    _selectCustomColor();
                    return;
                  }
                  setState(() {
                    _customRalMode = false;
                  });
                  _customRalController.clear();
                  _setColor(next, custom: false);
                },
                emptyLabel: '— Color not selected —',
              ),
            ),
            const SizedBox(width: 16),
            SizedBox(
              width: 220,
              child: TextField(
                controller: _productionColorCodeController,
                enabled: customMode,
                decoration: const InputDecoration(
                  labelText: 'Production color code',
                ),
                onChanged: widget.notifier.setProductionColorCode,
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        GridView.count(
          crossAxisCount: 4,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          crossAxisSpacing: 8,
          mainAxisSpacing: 8,
          childAspectRatio: 3.2,
          children: [
            for (final option in _standardColorOptions)
              _RalColorTile(
                label: option.label,
                color: _colorForCode(option.code),
                selected: selectedCode == _normalizeRalCode(option.code),
                onTap: () {
                  setState(() {
                    _customRalMode = false;
                  });
                  _customRalController.clear();
                  _setColor(option.code, custom: false);
                },
              ),
            _RalColorTile(
              label: customSelected
                  ? _labelForCode(rawSelectedColor ?? selectedCode!)
                  : 'Specify a custom color',
              color: customSelected ? customColor : null,
              selected: customMode,
              badge: customSelected && !customIsRal ? 'NOT RAL' : null,
              onTap: _selectCustomColor,
            ),
          ],
        ),
        if (customMode) ...[
          const SizedBox(height: 12),
          TextField(
            controller: _customRalController,
            decoration: const InputDecoration(
              labelText: 'Custom RAL / color',
              hintText: 'For example: 3024, DB 703 or free text',
            ),
            keyboardType: TextInputType.text,
            onChanged: (value) {
              if (!_customRalMode) {
                setState(() {
                  _customRalMode = true;
                });
              }
              _setColor(value, custom: true);
            },
          ),
          if (_sourceProfileColorEnabled) ...[
            const SizedBox(height: 12),
            _DropdownField(
              label: 'Source profile color',
              value: _sourceProfileColorValue,
              options: _sourceProfileColorOptions,
              idSelector: (option) => option.code,
              onChanged: widget.notifier.setSourceProfileColorCode,
              emptyLabel: '— Source profile color not selected —',
            ),
            const SizedBox(height: 6),
            Text(
              'This color selects the actual stock profile / SKU that will be coated to the Sonderfarbe and reserved from the warehouse.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
          const SizedBox(height: 8),
          Text(
            'The special-color surcharge is calculated separately and is not affected by the organization discount.',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
      ],
    );
  }
}

class _RalColorTile extends StatelessWidget {
  const _RalColorTile({
    required this.label,
    required this.color,
    required this.selected,
    required this.onTap,
    this.badge,
  });

  final String label;
  final Color? color;
  final bool selected;
  final VoidCallback onTap;
  final String? badge;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final background = color ?? theme.colorScheme.surfaceContainerHighest;
    final foreground = color == null || background.computeLuminance() > 0.45 ? Colors.black87 : Colors.white;

    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Container(
        decoration: BoxDecoration(
          color: background,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: selected ? theme.colorScheme.primary : theme.dividerColor,
            width: selected ? 2 : 1,
          ),
        ),
        padding: const EdgeInsets.all(8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Row(
              children: [
                Icon(
                  selected ? Icons.check_circle : Icons.radio_button_unchecked,
                  size: 16,
                  color: foreground,
                ),
                if (badge != null) ...[
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      badge!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: foreground,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                ],
              ],
            ),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall?.copyWith(
                color: foreground,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
      ),
    );
  }
}


class _SetContentsStep extends StatefulWidget {
  const _SetContentsStep({
    required this.contextData,
    required this.draft,
    required this.selectedTemplate,
    required this.notifier,
    required this.preview,
    required this.isLoadedCalculation,
    required this.diagnostics,
    required this.mediaRepository,
    required this.weights,
    required this.result,
    required this.postPlan,
    required this.onPostsDialogClosed,
    required this.onModuleFocusChanged,
    required this.onManufacturingFieldFocusChanged,
    required this.onUpdateFromDefaults,
    required this.onOpenRuleSet,
    required this.onOpenRuleMatrix,
  });

  final CalculatorContext contextData;
  final CalculatorDraft draft;
  final CalculatorTemplateOption? selectedTemplate;
  final CalculatorDraftNotifier notifier;
  final AsyncValue<CalculatorSetContentsPreview> preview;
  final bool isLoadedCalculation;
  final List<Map<String, dynamic>> diagnostics;
  final AdminResourceRepository mediaRepository;
  final Map<String, dynamic> weights;
  final CalculatorResult? result;
  final GeometryPreviewPostPlan Function() postPlan;
  final VoidCallback onPostsDialogClosed;
  final ValueChanged<int?> onModuleFocusChanged;
  final void Function(String? kind, int? fieldIndex) onManufacturingFieldFocusChanged;
  final Future<void> Function() onUpdateFromDefaults;
  final ValueChanged<String> onOpenRuleSet;
  final void Function(String matrixId, String? ruleSetId) onOpenRuleMatrix;

  @override
  State<_SetContentsStep> createState() => _SetContentsStepState();
}

class _SetContentsCalculationParamsCard extends StatelessWidget {
  const _SetContentsCalculationParamsCard({
    required this.addWallSealPressurePlate,
    required this.wallGutterBlendeLongLength,
    required this.missingSetPieceAbzugArticleNos,
    required this.includedMissingSetPieceAbzugArticleNos,
    required this.onAddWallSealPressurePlateChanged,
    required this.onWallGutterBlendeLongLengthChanged,
    required this.onSetMissingSetPieceAbzugForArticles,
    required this.onShowInfo,
  });

  final bool addWallSealPressurePlate;
  final bool wallGutterBlendeLongLength;
  final Set<String> missingSetPieceAbzugArticleNos;
  final Set<String> includedMissingSetPieceAbzugArticleNos;
  final ValueChanged<bool> onAddWallSealPressurePlateChanged;
  final ValueChanged<bool> onWallGutterBlendeLongLengthChanged;
  final void Function(Iterable<String> articleNos, bool included)
      onSetMissingSetPieceAbzugForArticles;
  final VoidCallback onShowInfo;

  @override
  Widget build(BuildContext context) {
    final allMissingSetPieceAbzugIncluded =
        missingSetPieceAbzugArticleNos.isNotEmpty &&
        missingSetPieceAbzugArticleNos.every(
          includedMissingSetPieceAbzugArticleNos.contains,
        );

    Widget toggle({
      required String label,
      required String tooltip,
      required bool value,
      required ValueChanged<bool> onChanged,
    }) {
      return Tooltip(
        message: tooltip,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Transform.scale(
              scale: 0.82,
              alignment: Alignment.centerLeft,
              child: Switch(value: value, onChanged: onChanged),
            ),
            const SizedBox(width: 2),
            Text(label, style: Theme.of(context).textTheme.bodySmall),
          ],
        ),
      );
    }

    return SizedBox(
      width: double.infinity,
      child: Card(
        margin: EdgeInsets.zero,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Calculation parameters',
                      style: Theme.of(context).textTheme.labelLarge,
                    ),
                    const SizedBox(height: 4),
                    Wrap(
                      spacing: 18,
                      runSpacing: 2,
                      children: [
                        toggle(
                          label: 'Anpressplatte für Wanddichtung',
                          tooltip:
                              'Adds article 6179 with the calculated Träger piece count.',
                          value: addWallSealPressurePlate,
                          onChanged: onAddWallSealPressurePlateChanged,
                        ),
                        toggle(
                          label: '16912 als Langmaß',
                          tooltip:
                              'Wenn aktiv, wird 16912 als Langmaß (ungeschnitten) ausgeliefert: bis 7000 mm Modulbreite 2 Stk. × Modulbreite, darüber AUFRUNDEN(Breite/7000) × 2 Stk. × halbe Modulbreite; die Glasbreite wird ohne Blenden-Abzug berechnet. Ab 14000 mm manuell eingeben.',
                          value: wallGutterBlendeLongLength,
                          onChanged: onWallGutterBlendeLongLengthChanged,
                        ),
                        if (missingSetPieceAbzugArticleNos.isNotEmpty)
                          toggle(
                            label: 'Include all set shortage Abzug',
                            tooltip:
                                'Include or exclude all Abzug positions where the calculated set contains fewer pieces than the matched standard set.',
                            value: allMissingSetPieceAbzugIncluded,
                            onChanged: (value) =>
                                onSetMissingSetPieceAbzugForArticles(
                              missingSetPieceAbzugArticleNos,
                              value,
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: 'Set calculation info',
                icon: const Icon(Icons.info_outline),
                onPressed: onShowInfo,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SetContentsStepState extends State<_SetContentsStep> {
  /// `AsyncValue.asData` is null while the preview reloads; keeping the last
  /// values keeps the set info (dialog) stable during a refresh.
  Map<String, dynamic> _lastSource = const <String, dynamic>{};
  List<Map<String, dynamic>> _lastStandardBom = const <Map<String, dynamic>>[];
  List<Map<String, dynamic>> _lastSetDeltaBom = const <Map<String, dynamic>>[];

  int _selectedModuleTabIndex = 0;
  final Map<int, String> _selectedManufacturingFieldByTab = <int, String>{};

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && widget.draft.setContents.isNotEmpty) {
        widget.onModuleFocusChanged(1);
      }
    });
  }

  void _showSetInfo(
    Map<String, dynamic> source,
    List<Map<String, dynamic>> standardBom,
    List<Map<String, dynamic>> setDeltaBom,
  ) {
    final key = source['key_json'] is Map ? source['key_json'] as Map : const {};
    final result = widget.result;
    double sectionSum(String section, String field) => (result?.visibleLines ?? const <Map<String, dynamic>>[])
        .where((line) => line['section'] == section)
        .fold(0.0, (sum, line) => sum + ((line[field] as num?)?.toDouble() ?? 0));
    String sectionPrice(String section) => result == null
        ? '—'
        : '${_moneyFormat.format(sectionSum(section, 'amount'))} · net ${_moneyFormat.format(sectionSum(section, 'netAmount'))}';
    int deltaCount(String kind) =>
        setDeltaBom.where((line) => line['source'] is Map && (line['source'] as Map)['delta_kind'] == kind).length;
    final optionPriceLists = (result?.sources['option_price_list_codes'] as List?)?.join(', ') ?? '';

    showDialog<void>(
      context: context,
      builder: (dialogContext) {
        void closeAnd(VoidCallback action) {
          Navigator.of(dialogContext).pop();
          action();
        }

        return AlertDialog(
          title: const Text('Set calculation info'),
          content: SizedBox(
            width: 560,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    _InfoChip(
                      label: 'Rule set',
                      value: '${source['rule_set_name'] ?? source['rule_set_id'] ?? '—'}',
                      onTap: '${source['rule_set_id'] ?? ''}'.trim().isEmpty
                          ? null
                          : () => closeAnd(() => widget.onOpenRuleSet('${source['rule_set_id']}')),
                    ),
                    _InfoChip(
                      label: 'Matrix',
                      value: '${source['matrix_name'] ?? source['matrix_code'] ?? '—'}',
                      onTap: '${source['rule_matrix_id'] ?? ''}'.trim().isEmpty
                          ? null
                          : () => closeAnd(() => widget.onOpenRuleMatrix(
                                '${source['rule_matrix_id']}',
                                '${source['rule_set_id'] ?? ''}'.trim().isEmpty
                                    ? null
                                    : '${source['rule_set_id']}',
                              )),
                    ),
                    _InfoChip(label: 'Row', value: '${source['row_no'] ?? '—'}'),
                    _InfoChip(
                      label: 'Kalkulationsmaß',
                      value: key['width_mm'] == null || key['depth_mm'] == null
                          ? '—'
                          : '${key['width_mm']} × ${key['depth_mm']} mm '
                              '(input ${widget.draft.widthMm ?? '—'} × ${widget.draft.depthMm ?? '—'} mm)',
                    ),
                    _InfoChip(
                      label: 'Standard lines',
                      value: source.isEmpty ? '—' : '${standardBom.length}',
                    ),
                    _InfoChip(
                      label: 'Delta lines',
                      value: source.isEmpty
                          ? '—'
                          : '${setDeltaBom.length} (Aufpreis ${deltaCount('positive')} · Abzug ${deltaCount('abzug')})',
                    ),
                    _InfoChip(
                      label: 'Set weight',
                      value: _weightText(widget.weights, 'set_kg', 'set_complete'),
                    ),
                    _InfoChip(label: 'Base set price', value: sectionPrice('base_set')),
                    _InfoChip(label: 'Set delta price', value: sectionPrice('set_delta')),
                    _InfoChip(label: 'Price list', value: '${result?.sources['price_list_code'] ?? '—'}'),
                    _InfoChip(
                      label: 'Delta price list',
                      value: optionPriceLists.isEmpty ? '—' : optionPriceLists,
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Text(
                  'Prices, weight and price lists come from the last calculation.',
                  style: Theme.of(dialogContext).textTheme.bodySmall,
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const Text('Close'),
            ),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    widget.preview.whenData((preview) {
      final needsSeed = widget.draft.setContents.isEmpty ||
          widget.draft.setContents.every((tab) => tab.items.isEmpty);
      if (needsSeed && preview.tabs.isNotEmpty) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          widget.notifier.seedSetContentsIfEmpty(
            preview.tabs,
            preserveStructure: widget.isLoadedCalculation,
          );
        });
      } else if (preview.tabs.isNotEmpty) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          widget.notifier.syncSetContentsFromPreview(preview.tabs);
        });
      }
    });

    final preview = widget.preview.asData?.value;
    final tabs = widget.draft.setContents.isNotEmpty
        ? widget.draft.setContents
        : preview?.tabs ?? const <CalculatorSetContentTab>[];
    final isLoading = widget.preview.isLoading && widget.draft.setContents.isEmpty;
    if (preview != null && preview.source.isNotEmpty) {
      _lastSource = preview.source;
      _lastStandardBom = preview.standardBom;
      _lastSetDeltaBom = preview.setDeltaBom;
    }
    final source = preview?.source.isNotEmpty == true ? preview!.source : _lastSource;
    final standardBom =
        preview?.source.isNotEmpty == true ? preview!.standardBom : _lastStandardBom;
    final setDeltaBom =
        preview?.source.isNotEmpty == true ? preview!.setDeltaBom : _lastSetDeltaBom;
    final missingSetPieceAbzugArticleNos = setDeltaBom
        .where(_isMissingSetPieceAbzugCase)
        .map(_bomArticleNo)
        .where((article) => article.isNotEmpty)
        .toSet();
    final hasMissingSetPieceAbzug = missingSetPieceAbzugArticleNos.isNotEmpty;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _SetContentsCalculationParamsCard(
          addWallSealPressurePlate: widget.draft.addWallSealPressurePlate,
          wallGutterBlendeLongLength: widget.draft.wallGutterBlendeLongLength,
          missingSetPieceAbzugArticleNos: missingSetPieceAbzugArticleNos,
          includedMissingSetPieceAbzugArticleNos:
              widget.draft.missingSetPieceAbzugArticleNos.toSet(),
          onAddWallSealPressurePlateChanged:
              widget.notifier.setAddWallSealPressurePlate,
          onWallGutterBlendeLongLengthChanged:
              widget.notifier.setWallGutterBlendeLongLength,
          onSetMissingSetPieceAbzugForArticles:
              widget.notifier.setMissingSetPieceAbzugForArticles,
          onShowInfo: () => _showSetInfo(source, standardBom, setDeltaBom),
        ),
        const SizedBox(height: 10),
        //const Text(
        //  'The module structure is fixed by the selected roof model. Calculated profile segments describe the physical construction and are not added to the price as ordinary options. Use Override only for a deliberate production correction; add separate manual components when required.',
        //),
        if (isLoading) ...[
          const LinearProgressIndicator(),
          const SizedBox(height: 8),
        ],
        widget.preview.maybeWhen(
          error: (error, _) => Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: _HintCard(
              icon: Icons.warning_amber_outlined,
              title: 'Set contents could not be calculated',
              text: '$error',
            ),
          ),
          orElse: () => const SizedBox.shrink(),
        ),
        Expanded(
          child: DefaultTabController(
            key: ValueKey('set-content-main-tabs-${tabs.map((tab) => tab.moduleRole).join('-')}'),
            length: 3,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: TabBar(
                        isScrollable: true,
                        tabAlignment: TabAlignment.start,
                        onTap: (index) {
                          if (index == 0) {
                            final selectionKey =
                                _selectedManufacturingFieldByTab[_selectedModuleTabIndex] ?? 'all';
                            widget.onModuleFocusChanged(_selectedModuleTabIndex + 1);
                            widget.onManufacturingFieldFocusChanged(
                              _manufacturingFieldKindFromKey(selectionKey),
                              _manufacturingFieldIndexFromKey(selectionKey),
                            );
                          } else {
                            widget.onModuleFocusChanged(null);
                            widget.onManufacturingFieldFocusChanged(null, null);
                          }
                        },
                        tabs: const [
                          Tab(text: 'Modules set'),
                          Tab(text: 'Standard set'),
                          Tab(text: 'Current set delta'),
                        ],
                      ),
                    ),
                    const SizedBox(width: 12),
                    FilledButton.tonalIcon(
                      onPressed: widget.draft.templateId == null ? null : widget.onUpdateFromDefaults,
                      icon: const Icon(Icons.refresh),
                      label: const Text('Recalculate'),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Expanded(
                  child: TabBarView(
                    children: [
                      tabs.isEmpty
                          ? const _HintCard(
                              icon: Icons.view_list_outlined,
                              title: 'No calculated segments',
                              text: 'Complete the model, dimensions and roof Parameters module first. A missing standard rule row does not prevent geometry BOM calculation, but it prevents set-delta pricing.',
                            )
                          : _setContentTabs(
                              context,
                              tabs,
                              hasMissingSetPieceAbzug:
                                  hasMissingSetPieceAbzug,
                            ),
                      _BomSummaryList(
                        contextData: widget.contextData,
                        mediaRepository: widget.mediaRepository,
                        title: 'Standard set from price grid',
                        subtitle: 'Used only as the comparison basis for Zusatzgröße / Abzug.',
                        emptyText: 'No standard-set components were returned by the matched price-grid row.',
                        lines: standardBom,
                      ),
                      _BomSummaryList(
                        contextData: widget.contextData,
                        mediaRepository: widget.mediaRepository,
                        title: 'Current set delta',
                        subtitle: 'Only these differences are price-relevant; the calculated BOM itself is not.',
                        emptyText: 'The current calculated set has no price-relevant differences from the standard set.',
                        lines: setDeltaBom,
                        showDeltaDirection: true,
                        includedMissingSetPieceAbzugArticleNos: widget
                            .draft.missingSetPieceAbzugArticleNos
                            .toSet(),
                        onSetMissingSetPieceAbzugForArticle: widget.notifier
                            .setMissingSetPieceAbzugForArticle,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _setContentTabs(
    BuildContext context,
    List<CalculatorSetContentTab> tabs, {
    required bool hasMissingSetPieceAbzug,
  }) {
    return DefaultTabController(
      key: ValueKey('set-content-tabs-${tabs.map((tab) => tab.moduleRole).join('-')}'),
      length: tabs.length,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: TabBar(
                  isScrollable: true,
                  tabAlignment: TabAlignment.start,
                  onTap: (index) {
                    setState(() => _selectedModuleTabIndex = index);
                    widget.onModuleFocusChanged(index + 1);
                    final selectionKey =
                        _selectedManufacturingFieldByTab[index] ?? 'all';
                    widget.onManufacturingFieldFocusChanged(
                      _manufacturingFieldKindFromKey(selectionKey),
                      _manufacturingFieldIndexFromKey(selectionKey),
                    );
                  },
                  tabs: [for (final tab in tabs) Tab(text: tab.label)],
                ),
              ),
              if (hasMissingSetPieceAbzug) ...[
                const SizedBox(width: 10),
                Flexible(
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: Tooltip(
                      message:
                          'At least one profile has fewer pieces than the matched standard set. Review Current set delta before pricing the Abzug.',
                      child: Container(
                        constraints: const BoxConstraints(maxWidth: 360),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 9,
                          vertical: 5,
                        ),
                        decoration: BoxDecoration(
                          color: Theme.of(context)
                              .colorScheme
                              .errorContainer
                              .withValues(alpha: 0.55),
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.warning_amber_outlined,
                              size: 15,
                              color: Theme.of(context)
                                  .colorScheme
                                  .onErrorContainer,
                            ),
                            const SizedBox(width: 5),
                            Flexible(
                              child: Text(
                                'Set quantity Abzug requires review',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(context)
                                    .textTheme
                                    .labelSmall
                                    ?.copyWith(
                                      color: Theme.of(context)
                                          .colorScheme
                                          .onErrorContainer,
                                      fontWeight: FontWeight.w600,
                                    ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 10),
          Expanded(
            child: TabBarView(
              children: [
                for (var tabIndex = 0; tabIndex < tabs.length; tabIndex++)
                  _SetContentTabTable(
                    contextData: widget.contextData,
                    mediaRepository: widget.mediaRepository,
                    tab: tabs[tabIndex],
                    tabIndex: tabIndex,
                    diagnostics: _diagnosticsForTab(tabs, tabIndex),
                    onToggleItem: (itemIndex) => widget.notifier.toggleSetContentItemEnabled(tabIndex, itemIndex),
                    onDeleteManual: (itemIndex) => widget.notifier.removeManualSetContentItem(tabIndex, itemIndex),
                    onDuplicateItem: (itemIndex) => widget.notifier.duplicateSetContentItem(tabIndex, itemIndex),
                    onCommitItemValues: (
                      itemIndex, {
                      num? quantity,
                      num? lengthMm,
                      bool updateLength = false,
                    }) =>
                        widget.notifier.updateSetContentItemValues(
                      tabIndex,
                      itemIndex,
                      quantity: quantity,
                      lengthMm: lengthMm,
                      updateLength: updateLength,
                    ),
                    onResetItem: (itemIndex) => widget.notifier.resetSetContentItemOverride(tabIndex, itemIndex),
                    onEditModuleComponents: () => _showModuleComponentEditor(tabIndex),
                    onEditCutsAndPosts: () => _showCutsAndPostsEditor(tabIndex),
                    wallGutterBlendeRulesEnabled: tabs[tabIndex].geometryBool(
                      'wall_gutter_blende_rules_enabled',
                      widget.selectedTemplate
                              ?.wallGutterBlendeLegacyRulesEnabledDefault ??
                          false,
                    ),
                    onWallGutterBlendeRulesChanged: (enabled) => widget
                        .notifier
                        .setSetContentModuleWallGutterBlendeRules(
                          tabIndex,
                          enabled,
                        ),
                    onAddManual: () => _showAddManualComponent(tabIndex),
                    selectedManufacturingFieldKey:
                        _selectedManufacturingFieldByTab[tabIndex] ?? 'all',
                    onManufacturingFieldSelected: (selectionKey) {
                      final key = selectionKey ?? 'all';
                      setState(() => _selectedManufacturingFieldByTab[tabIndex] = key);
                      widget.onModuleFocusChanged(tabIndex + 1);
                      widget.onManufacturingFieldFocusChanged(
                        _manufacturingFieldKindFromKey(key),
                        _manufacturingFieldIndexFromKey(key),
                      );
                    },
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _showModuleComponentEditor(int tabIndex) async {
    if (tabIndex < 0 || tabIndex >= widget.draft.setContents.length) return;
    final tab = widget.draft.setContents[tabIndex];
    final rows = _moduleEditorRowsForTab(tab);
    final changes = await showDialog<List<CalculatorSetContentArticleOverride>>(
      context: context,
      builder: (_) => _ModuleComponentEditorDialog(
        moduleLabel: tab.label,
        rows: rows,
      ),
    );
    if (!mounted || changes == null || changes.isEmpty) return;
    final confirmed = await _confirmModuleComponentChanges(rows, changes);
    if (!mounted || !confirmed) return;
    widget.notifier.applySetContentArticleOverrides(tabIndex, changes);
  }

  // "Rinnenstöße und Pfosten": the cut points of the continuous gutter (with ≥ 2 pieces in this tab) and the free
  // posts of the roof. Each choice goes to the draft at once, so the previews move the arrows and posts while the
  // dialog is open; the server warns about joints that are not on a beam. A "+" copy of a piece is one more piece;
  // the cuts still divide the calculated gutter length.
  Future<void> _showCutsAndPostsEditor(int tabIndex) async {
    final pieces = geometryPreviewGutterPieces(widget.draft.setContents[tabIndex]);
    final source = pieces.isEmpty ? const <String, dynamic>{} : pieces.first.$2.sourceComponent;
    final rawBeams = source['gutter_beam_positions_mm'];
    final totalMm = pieces.fold<double>(
      0,
      (sum, piece) => sum + (piece.$2.isCalculated ? piece.$2.calculatedLengthMm ?? piece.$2.lengthMm ?? 0 : 0).toDouble(),
    );
    await showDialog<void>(
      context: context,
      barrierColor: Colors.black12,
      builder: (_) => _CutsAndPostsDialog(
        totalMm: totalMm,
        beamsMm: [
          if (rawBeams is List)
            for (final value in rawBeams)
              if (value is num) value.toDouble(),
        ],
        maxPieceMm: (source['gutter_max_piece_length_mm'] as num?)?.toDouble() ?? totalMm,
        initialCutsMm: pieces.length < 2
            ? const []
            : geometryPreviewGutterCutPositionsMm([widget.draft.setContents[tabIndex]]),
        postPlan: widget.postPlan,
        onPostsChanged: widget.notifier.setPostPositions,
        onChanged: (cutsMm) => _applyGutterCuts(tabIndex, totalMm, cutsMm),
        // Back to the calculated cut: calculated pieces automatic again, copied pieces removed (last first).
        onReset: () {
          final pieces = geometryPreviewGutterPieces(widget.draft.setContents[tabIndex]);
          for (final (index, item) in pieces) {
            if (item.isCalculated) widget.notifier.resetSetContentItemOverride(tabIndex, index);
          }
          final copies = [for (final (index, item) in pieces) if (!item.isCalculated) index]..sort();
          for (final index in copies.reversed) {
            widget.notifier.removeManualSetContentItem(tabIndex, index);
          }
        },
      ),
    );
    if (mounted) widget.onPostsDialogClosed();
  }

  // Piece lengths from the cut points; a piece back at its calculated length becomes automatic again.
  void _applyGutterCuts(int tabIndex, double totalMm, List<double> cutsMm) {
    final bounds = [0.0, ...cutsMm, totalMm];
    final pieces = geometryPreviewGutterPieces(widget.draft.setContents[tabIndex]);
    for (var i = 0; i < pieces.length && i + 1 < bounds.length; i++) {
      final (index, item) = pieces[i];
      final lengthMm = ((bounds[i + 1] - bounds[i]) * 10).round() / 10;
      final calculated = item.calculatedLengthMm?.toDouble();
      if (calculated != null && (calculated - lengthMm).abs() < 0.05) {
        widget.notifier.resetSetContentItemOverride(tabIndex, index);
      } else {
        widget.notifier.updateSetContentItemValues(tabIndex, index, lengthMm: lengthMm, updateLength: true);
      }
    }
  }

  Future<bool> _confirmModuleComponentChanges(
    List<_ModuleEditorRow> rows,
    List<CalculatorSetContentArticleOverride> changes,
  ) async {
    final names = {for (final row in rows) row.articleNo: row.name};
    String changeText(CalculatorSetContentArticleOverride change) {
      final label = [change.articleNo, names[change.articleNo] ?? '']
          .where((part) => part.trim().isNotEmpty)
          .join(' · ');
      if (change.resetToCalculated) return '$label → back to calculated values';
      if (!change.enabled) return '$label → excluded from the construction';
      return '$label → ${change.quantity} pcs · ${change.installedLengthMm} mm installed length';
    }

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Apply construction change?'),
        content: SizedBox(
          width: 600,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'These articles drive the roof construction. Saving them recalculates the module geometry, the Covering glass fields (sheet count, width and length) and the dependent components 15184, 15189 and 16912 on the other calculator steps.',
              ),
              const SizedBox(height: 12),
              for (final change in changes)
                Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Text(changeText(change)),
                ),
              const SizedBox(height: 12),
              const Text(
                'The change is stored and recalculated in one step only after you confirm.',
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Apply and recalculate'),
          ),
        ],
      ),
    );
    return confirmed ?? false;
  }

  Future<void> _showAddManualComponent(int tabIndex) async {
    final allowedArticleKeys = _manualSetContentArticleKeys(widget.selectedTemplate);
    // Variants in a frame color (Colors reference or BLANK) only in the color the
    // set is built from, as the server's catalog color: the roof color, for a
    // Sonderfarbe the source profile color that is coated. Articles without
    // frame-color variants (e.g. BLANK only) and other colors (SWZ) stay.
    final standardColors = (widget.contextData.references['colors'] ?? const <CalculatorOption>[])
        .map((option) => _normalizeRalCode(option.code))
        .whereType<String>()
        .toSet();
    final frameColors = {...standardColors, _uncoatedProfileColorCode};
    final roofColor = _normalizeRalCode(widget.draft.colorCode);
    final setColor = roofColor == null || standardColors.contains(roofColor)
        ? roofColor
        : _normalizeRalCode(widget.draft.sourceProfileColorCode) ?? roofColor;
    final selectableVariants = widget.contextData.templateSetCatalogVariants
        .where((entry) => entry.isSelectable)
        .toList(growable: false);
    final frameColoredItemIds = {
      for (final variant in selectableVariants)
        if (standardColors.contains(_normalizeRalCode(variant.colorCode))) variant.catalogItemId,
    };
    final variants = selectableVariants.where((variant) {
      final color = _normalizeRalCode(variant.colorCode);
      return setColor == null ||
          color == setColor ||
          !frameColors.contains(color) ||
          !frameColoredItemIds.contains(variant.catalogItemId);
    }).toList(growable: false);
    final candidates = widget.contextData
        .templateSetCatalogItemsFor(widget.draft.templateId)
        .where(
          (item) => _catalogItemMatchesArticleKeys(
            widget.contextData,
            item,
            allowedArticleKeys,
          ),
        )
        // An article with variants needs one in the allowed color.
        .where(
          (item) =>
              variants.any((variant) => variant.catalogItemId == item.id) ||
              !selectableVariants.any((variant) => variant.catalogItemId == item.id),
        )
        .toList(growable: false);
    if (candidates.isEmpty) {
      showTopNotification(
        context,
        allowedArticleKeys.isEmpty
            ? 'No manual Set Contents articles are configured in the template Parameters module.'
            : 'No active Catalog Items were found for the manual Set Contents article list.',
        type: TopNotificationType.error,
      );
      return;
    }

    final selection = await showDialog<_ManualComponentSelection>(
      context: context,
      builder: (_) => _ManualComponentDialog(
        candidates: candidates,
        variants: variants,
        mediaRepository: widget.mediaRepository,
      ),
    );
    if (selection == null) return;
    final selectionKey = _selectedManufacturingFieldByTab[tabIndex] ?? 'all';
    final fieldKind = _manufacturingFieldKindFromKey(selectionKey);
    final fieldIndex = _manufacturingFieldIndexFromKey(selectionKey);
    final fieldCount = fieldKind == null
        ? null
        : _manufacturingFieldCountForKind(
            widget.draft.setContents[tabIndex],
            fieldKind,
          );
    widget.notifier.addManualSetContentItem(
      tabIndex,
      selection.item,
      variant: selection.variant,
      quantity: selection.quantity,
      salesUnitCode: selection.salesUnitCode,
      lengthMm: selection.lengthMm,
      manufacturingFieldKind: fieldKind,
      manufacturingFieldIndex: fieldIndex,
      manufacturingFieldCount: fieldCount,
    );
  }

  List<Map<String, dynamic>> _diagnosticsForTab(List<CalculatorSetContentTab> tabs, int tabIndex) {
    final manualBefore = tabs.take(tabIndex).fold<int>(
      0,
      (sum, tab) => sum + tab.items.where((entry) => entry.enabled && entry.isManual).length,
    );
    final manualCount = tabs[tabIndex].items.where((entry) => entry.enabled && entry.isManual).length;
    return widget.diagnostics.skip(manualBefore).take(manualCount).toList(growable: false);
  }
}


class _ManualComponentSelection {
  const _ManualComponentSelection({
    required this.item,
    required this.quantity,
    required this.salesUnitCode,
    this.variant,
    this.lengthMm,
  });

  final CalculatorCatalogItemOption item;
  final CalculatorCatalogVariantOption? variant;
  final num quantity;
  final String salesUnitCode;
  final int? lengthMm;
}

class _ManualComponentDialog extends StatefulWidget {
  const _ManualComponentDialog({
    required this.candidates,
    required this.variants,
    required this.mediaRepository,
  });

  final List<CalculatorCatalogItemOption> candidates;
  final List<CalculatorCatalogVariantOption> variants;
  final AdminResourceRepository mediaRepository;

  @override
  State<_ManualComponentDialog> createState() => _ManualComponentDialogState();
}

class _ManualComponentDialogState extends State<_ManualComponentDialog> {
  final _itemController = TextEditingController();
  final _variantController = TextEditingController();
  final _quantityController = TextEditingController(text: '1');
  final _lengthController = TextEditingController();
  final _itemFocusNode = FocusNode();
  final _variantFocusNode = FocusNode();

  String? _itemId;
  String? _variantId;

  @override
  void dispose() {
    _itemController.dispose();
    _variantController.dispose();
    _quantityController.dispose();
    _lengthController.dispose();
    _itemFocusNode.dispose();
    _variantFocusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final item = _selectedItem;
    final variants = item == null ? const <CalculatorCatalogVariantOption>[] : _variantsFor(item.id);
    final variant = _selectedVariant;
    final requiresVariant = item != null && variants.isNotEmpty;
    const selectedUnit = 'piece';
    final canAdd = item != null && (!requiresVariant || variant != null);

    return AlertDialog(
      title: const Text('Add manual Set Contents component'),
      content: SizedBox(
        width: 780,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 560),
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text(
                  'Only articles configured in the template Parameters module are available. They can be added to any segment independently of the current geometry conditions. Quantity and cut length remain editable; the sales unit is always pieces.',
                ),
                const SizedBox(height: 14),
                _SearchableOptionField<CalculatorCatalogItemOption>(
                  label: 'Catalog item from Parameters',
                  hintText: 'Type article number or name',
                  controller: _itemController,
                  focusNode: _itemFocusNode,
                  options: widget.candidates,
                  displayStringForOption: _itemLabel,
                  searchStringForOption: _itemSearchText,
                  leadingBuilder: (candidate) => _CatalogNomenclatureMedia(
                    item: candidate,
                    repository: widget.mediaRepository,
                    size: 36,
                  ),
                  onSelected: _selectItem,
                ),
                if (item != null) ...[
                  const SizedBox(height: 14),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _CatalogOptionMediaPreview(
                        item: item,
                        variant: variant,
                        repository: widget.mediaRepository,
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Text(item.displayName, style: Theme.of(context).textTheme.titleSmall),
                            const SizedBox(height: 10),
                            _SearchableOptionField<CalculatorCatalogVariantOption>(
                              label: variants.isEmpty ? 'Catalog variant / SKU (none available)' : 'Catalog variant / SKU',
                              hintText: variants.isEmpty ? 'This Catalog Item has no variants' : 'Type SKU, article, color or length',
                              controller: _variantController,
                              focusNode: _variantFocusNode,
                              enabled: variants.isNotEmpty,
                              options: variants,
                              displayStringForOption: _variantLabel,
                              searchStringForOption: _variantSearchText,
                              leadingBuilder: (candidate) => _CatalogNomenclatureMedia(
                                item: item,
                                variant: candidate,
                                repository: widget.mediaRepository,
                                size: 36,
                              ),
                              onSelected: _selectVariant,
                            ),
                            const SizedBox(height: 12),
                            Wrap(
                              spacing: 12,
                              runSpacing: 12,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                SizedBox(
                                  width: 110,
                                  child: TextField(
                                    controller: _quantityController,
                                    keyboardType: TextInputType.number,
                                    decoration: const InputDecoration(labelText: 'Quantity'),
                                  ),
                                ),
                                SizedBox(
                                  width: 150,
                                  child: DropdownButtonFormField<String>(
                                    key: ValueKey('manual-unit-${item.id}-${variant?.id ?? ''}-$selectedUnit'),
                                    initialValue: selectedUnit,
                                    isExpanded: true,
                                    decoration: const InputDecoration(labelText: 'Sales unit'),
                                    items: const [
                                      DropdownMenuItem(value: 'piece', child: Text('Stück')),
                                    ],
                                    onChanged: null,
                                  ),
                                ),
                                if (_isProfile(item))
                                  SizedBox(
                                    width: 160,
                                    child: TextField(
                                      controller: _lengthController,
                                      keyboardType: TextInputType.number,
                                      decoration: const InputDecoration(labelText: 'Length', suffixText: 'mm'),
                                    ),
                                  ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
        FilledButton(
          onPressed: canAdd ? () => _submit(item, variant, selectedUnit) : null,
          child: const Text('Add'),
        ),
      ],
    );
  }

  CalculatorCatalogItemOption? get _selectedItem => widget.candidates
      .where((entry) => entry.id == _itemId)
      .cast<CalculatorCatalogItemOption?>()
      .firstOrNull;

  CalculatorCatalogVariantOption? get _selectedVariant => widget.variants
      .where((entry) => entry.id == _variantId)
      .cast<CalculatorCatalogVariantOption?>()
      .firstOrNull;

  List<CalculatorCatalogVariantOption> _variantsFor(String itemId) => widget.variants
      .where((entry) => entry.catalogItemId == itemId && entry.isSelectable)
      .toList(growable: false);

  void _selectItem(CalculatorCatalogItemOption item) {
    final variants = _variantsFor(item.id);
    final onlyVariant = variants.length == 1 ? variants.first : null;
    setState(() {
      _itemId = item.id;
      _variantId = onlyVariant?.id;
      _itemController.text = _itemLabel(item);
      _variantController.text = onlyVariant == null ? '' : _variantLabel(onlyVariant);
      _lengthController.text = '${onlyVariant?.lengthMm ?? item.defaultLengthMm ?? ''}';
    });
    if (onlyVariant == null && variants.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _variantFocusNode.requestFocus();
      });
    }
  }

  void _selectVariant(CalculatorCatalogVariantOption variant) {
    final item = _selectedItem;
    setState(() {
      _variantId = variant.id;
      _variantController.text = _variantLabel(variant);
      _lengthController.text = '${variant.lengthMm ?? item?.defaultLengthMm ?? ''}';
    });
  }

  void _submit(
    CalculatorCatalogItemOption item,
    CalculatorCatalogVariantOption? variant,
    String salesUnitCode,
  ) {
    final quantity = num.tryParse(_quantityController.text.replaceAll(',', '.')) ?? 1;
    final lengthMm = _isProfile(item) ? int.tryParse(_lengthController.text.trim()) : null;
    Navigator.of(context).pop(
      _ManualComponentSelection(
        item: item,
        variant: variant,
        quantity: quantity <= 0 ? 1 : quantity,
        salesUnitCode: salesUnitCode,
        lengthMm: lengthMm,
      ),
    );
  }

  bool _isProfile(CalculatorCatalogItemOption item) => item.itemTypeCode.toLowerCase().contains('profile');

  String _itemLabel(CalculatorCatalogItemOption item) =>
      _joinDistinctTextParts([item.profileNo, item.baseCode, item.name]);

  String _itemSearchText(CalculatorCatalogItemOption item) =>
      _joinDistinctTextParts([item.profileNo, item.baseCode, item.name, item.shortName, item.itemTypeCode]);

  String _variantLabel(CalculatorCatalogVariantOption variant) => _joinDistinctTextParts([
        variant.variantSku,
        variant.articleNo,
        variant.profileNo,
        variant.colorName,
        variant.colorCode,
        _formatLengthMm(variant.lengthMm),
      ]);

  String _variantSearchText(CalculatorCatalogVariantOption variant) => _joinDistinctTextParts([
        _variantLabel(variant),
        variant.systemCode,
        variant.systemName,
        variant.glassTypeCode,
        variant.coatingTypeCode,
      ]);

}

const _missingSetPieceAbzugArticleNos = {'15698', '15184', '15189'};

String _bomArticleNo(Map<String, dynamic> line) {
  return '${line['article_no'] ?? line['profile_no'] ?? ''}'.trim();
}

bool _isMissingSetPieceAbzugCase(Map<String, dynamic> line) {
  final source = line['source'] is Map
      ? Map<String, dynamic>.from(line['source'] as Map)
      : const <String, dynamic>{};
  if (source['legacy_missing_set_piece_abzug_case'] == true) return true;
  return source['delta_kind'] == 'abzug' &&
      _missingSetPieceAbzugArticleNos.contains(_bomArticleNo(line)) &&
      _num(source['legacy_missing_standard_pieces']) > 0;
}

class _BomSummaryList extends StatefulWidget {
  const _BomSummaryList({
    required this.contextData,
    required this.mediaRepository,
    required this.title,
    required this.subtitle,
    required this.emptyText,
    required this.lines,
    this.showDeltaDirection = false,
    this.includedMissingSetPieceAbzugArticleNos = const {},
    this.onSetMissingSetPieceAbzugForArticle,
  });

  final CalculatorContext contextData;
  final AdminResourceRepository mediaRepository;
  final String title;
  final String subtitle;
  final String emptyText;
  final List<Map<String, dynamic>> lines;
  final bool showDeltaDirection;
  final Set<String> includedMissingSetPieceAbzugArticleNos;
  final void Function(String articleNo, bool included)?
      onSetMissingSetPieceAbzugForArticle;

  @override
  State<_BomSummaryList> createState() => _BomSummaryListState();
}

class _BomSummaryListState extends State<_BomSummaryList> {
  final _scrollController = ScrollController();

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final missingSetPieceArticles = widget.lines
        .where(_isMissingSetPieceAbzugCase)
        .map(_bomArticleNo)
        .where((article) => article.isNotEmpty)
        .toSet();

    return Card(
      margin: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  widget.title,
                  style: Theme.of(context).textTheme.titleSmall,
                ),
                const SizedBox(height: 3),
                Text(widget.subtitle, style: Theme.of(context).textTheme.bodySmall),
              ],
            ),
          ),
          const Divider(height: 1),
          if (missingSetPieceArticles.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 5, 11, 4),
              child: Row(
                children: [
                  const Spacer(),
                  Text(
                    'Include in price',
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(
                          color: Theme.of(context)
                              .colorScheme
                              .onSurfaceVariant,
                        ),
                  ),
                  const SizedBox(width: 5),
                  const SizedBox(width: 40),
                ],
              ),
            ),
          if (widget.lines.isEmpty)
            Expanded(child: Center(child: Padding(padding: const EdgeInsets.all(16), child: Text(widget.emptyText))))
          else
            Expanded(
              child: Scrollbar(
                controller: _scrollController,
                thumbVisibility: true,
                trackVisibility: true,
                child: ListView.separated(
                  controller: _scrollController,
                  padding: const EdgeInsets.only(right: 8, bottom: 4),
                  itemCount: widget.lines.length,
                  separatorBuilder: (_, __) => const Divider(height: 1),
                  itemBuilder: (context, index) {
                    final line = widget.lines[index];
                    final articleNo = _bomArticleNo(line);
                    final isMissingSetPieceCase =
                        _isMissingSetPieceAbzugCase(line);
                    return ListTile(
                      dense: true,
                      leading: _CatalogNomenclatureMedia(
                        item: _catalogItemForBomLine(widget.contextData, line),
                        repository: widget.mediaRepository,
                      ),
                      title: Text('${line['article_no'] ?? line['profile_no'] ?? '—'} · ${line['name'] ?? 'Component'}'),
                      subtitle: Text(_bomLineDescription(line)),
                      trailing: _BomSummaryTrailing(
                        quantityText: '${_num(line['quantity'])} ${_formatUnitLabel('${line['unit_code'] ?? 'piece'}')}',
                        deltaKind: widget.showDeltaDirection ? _deltaKind(line) : null,
                        includeMissingSetPieceAbzug:
                            isMissingSetPieceCase
                                ? widget
                                    .includedMissingSetPieceAbzugArticleNos
                                    .contains(articleNo)
                                : null,
                        onIncludeMissingSetPieceAbzugChanged:
                            isMissingSetPieceCase &&
                                    articleNo.isNotEmpty &&
                                    widget.onSetMissingSetPieceAbzugForArticle !=
                                        null
                                ? (value) => widget
                                    .onSetMissingSetPieceAbzugForArticle!(
                                      articleNo,
                                      value,
                                    )
                                : null,
                      ),
                    );
                  },
                ),
              ),
            ),
        ],
      ),
    );
  }

  String? _deltaKind(Map<String, dynamic> line) {
    final source = line['source'] is Map
        ? Map<String, dynamic>.from(line['source'] as Map)
        : const <String, dynamic>{};
    final kind = '${source['delta_kind'] ?? ''}'.trim().toLowerCase();
    if (kind == 'positive' || kind == 'abzug') return kind;
    return null;
  }

  String _bomLineDescription(Map<String, dynamic> line) {
    final source = line['source'] is Map ? Map<String, dynamic>.from(line['source'] as Map) : const <String, dynamic>{};
    final kind = source['delta_kind']?.toString();
    if (kind != null) {
      return 'Standard ${source['standard_quantity'] ?? '—'} · calculated ${source['calculated_quantity'] ?? '—'} · $kind';
    }
    final segments = line['segments'] is List ? line['segments'] as List : const [];
    if (segments.isEmpty) return '${source['source_type'] ?? 'standard_set'}';
    return segments.whereType<Map>().map((raw) {
      final segment = Map<String, dynamic>.from(raw);
      return '${segment['module'] ?? 'main'}: ${segment['quantity'] ?? 0} × ${_formatLengthNumber(_num(segment['length_mm']))} mm';
    }).join(' · ');
  }
}

class _BomSummaryTrailing extends StatelessWidget {
  const _BomSummaryTrailing({
    required this.quantityText,
    required this.deltaKind,
    this.includeMissingSetPieceAbzug,
    this.onIncludeMissingSetPieceAbzugChanged,
  });

  final String quantityText;
  final String? deltaKind;
  final bool? includeMissingSetPieceAbzug;
  final ValueChanged<bool>? onIncludeMissingSetPieceAbzugChanged;

  @override
  Widget build(BuildContext context) {
    final isPositive = deltaKind == 'positive';
    final isAbzug = deltaKind == 'abzug';
    if (!isPositive && !isAbzug && includeMissingSetPieceAbzug == null) {
      return Text(quantityText);
    }

    final colorScheme = Theme.of(context).colorScheme;
    final icon = isPositive ? Icons.arrow_upward_rounded : Icons.arrow_downward_rounded;
    final color = isPositive ? colorScheme.primary : colorScheme.error;
    final tooltip = isPositive ? 'Positive set delta' : 'Abzug';

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (includeMissingSetPieceAbzug != null) ...[
          SizedBox(
            width: 40,
            child: Tooltip(
              message: includeMissingSetPieceAbzug!
                  ? 'This missing-set-quantity Abzug is included in price.'
                  : 'This missing-set-quantity Abzug is excluded from price.',
              child: Checkbox(
                value: includeMissingSetPieceAbzug,
                onChanged: onIncludeMissingSetPieceAbzugChanged == null
                    ? null
                    : (value) => onIncludeMissingSetPieceAbzugChanged!(
                          value ?? false,
                        ),
                visualDensity: VisualDensity.compact,
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
            ),
          ),
          const SizedBox(width: 10),
        ],
        Text(quantityText),
        if (isPositive || isAbzug) ...[
          const SizedBox(width: 6),
          Tooltip(
            message: tooltip,
            child: Icon(icon, size: 18, color: color),
          ),
        ],
      ],
    );
  }
}

class _InfoChip extends StatelessWidget {
  const _InfoChip({required this.label, required this.value, this.onTap});

  final String label;
  final String value;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final chip = Chip(
      avatar: onTap == null ? null : const Icon(Icons.open_in_new, size: 15),
      label: Text('$label: $value', overflow: TextOverflow.ellipsis),
      visualDensity: VisualDensity.compact,
    );
    if (onTap == null) return chip;
    return InkWell(
      borderRadius: BorderRadius.circular(20),
      onTap: onTap,
      child: chip,
    );
  }
}

CalculatorCatalogItemOption? _catalogItemForBomLine(
  CalculatorContext contextData,
  Map<String, dynamic> line,
) {
  final source = line['source'] is Map
      ? Map<String, dynamic>.from(line['source'] as Map)
      : line['source_component'] is Map
          ? Map<String, dynamic>.from(line['source_component'] as Map)
          : const <String, dynamic>{};
  return _findCatalogItem(
    contextData,
    id: _stringFromRaw(line['catalog_item_id'] ?? source['catalog_item_id']),
    codes: [
      _stringFromRaw(line['article_no']),
      _stringFromRaw(line['profile_no']),
      _stringFromRaw(line['base_code']),
      _stringFromRaw(source['article_no']),
      _stringFromRaw(source['profile_no']),
      _stringFromRaw(source['base_code']),
      _stringFromRaw(source['target_code']),
    ],
  );
}

CalculatorCatalogItemOption? _catalogItemForSetContent(
  CalculatorContext contextData,
  CalculatorSetContentItem item,
) {
  return _findCatalogItem(
    contextData,
    id: item.catalogItemId,
    codes: [item.articleNo, item.profileNo, item.baseCode],
  );
}

CalculatorCatalogItemOption? _findCatalogItem(
  CalculatorContext contextData, {
  String? id,
  Iterable<String?> codes = const [],
}) {
  final normalizedId = id?.trim();
  final allCatalogItems = <CalculatorCatalogItemOption>[
    ...contextData.optionCatalogItems,
    ...contextData.templateSetCatalogItems,
  ];
  CalculatorCatalogItemOption? idMatch;
  if (normalizedId != null && normalizedId.isNotEmpty) {
    idMatch = allCatalogItems
        .where((entry) => entry.id == normalizedId)
        .cast<CalculatorCatalogItemOption?>()
        .firstOrNull;
    if (idMatch != null && _catalogItemHasMedia(idMatch)) return idMatch;
  }

  final wanted = <String>{};
  for (final code in codes) {
    wanted.addAll(_catalogCodeKeys(code));
  }
  if (wanted.isEmpty) return idMatch;

  CalculatorCatalogItemOption? canonicalMatch;
  CalculatorCatalogItemOption? prefixedMatch;
  for (final item in allCatalogItems) {
    final itemKeys = <String>{
      ..._catalogCodeKeys(item.profileNo),
      ..._catalogCodeKeys(item.baseCode),
      ..._catalogCodeKeys(_stringFromRaw(item.raw['article_no'])),
    };
    if (itemKeys.intersection(wanted).isEmpty) continue;
    final baseCode = item.baseCode.trim();
    if (!baseCode.contains(':')) {
      if (_catalogItemHasMedia(item)) return item;
      canonicalMatch ??= item;
    } else {
      prefixedMatch ??= item;
    }
  }
  return canonicalMatch ?? idMatch ?? prefixedMatch;
}

bool _catalogItemHasMedia(CalculatorCatalogItemOption item) {
  return (item.mediaLargeFileId?.trim().isNotEmpty ?? false)
      || (item.mediaFileId?.trim().isNotEmpty ?? false);
}

Set<String> _manualSetContentArticleKeys(CalculatorTemplateOption? template) {
  final result = <String>{};
  for (final articleNo in template?.manualSetContentArticleNos ?? const <String>[]) {
    result.addAll(_catalogCodeKeys(articleNo));
  }
  return result;
}

bool _catalogItemMatchesArticleKeys(
  CalculatorContext contextData,
  CalculatorCatalogItemOption item,
  Set<String> articleKeys,
) {
  if (articleKeys.isEmpty) return false;
  final itemKeys = <String>{
    ..._catalogCodeKeys(item.profileNo),
    ..._catalogCodeKeys(item.baseCode),
    ..._catalogCodeKeys(_stringFromRaw(item.raw['article_no'])),
    ..._catalogCodeKeys(_stringFromRaw(item.raw['matched_code'])),
  };
  if (itemKeys.intersection(articleKeys).isNotEmpty) return true;
  return contextData.templateSetCatalogVariants.any(
    (variant) {
      if (variant.catalogItemId != item.id) return false;
      final variantKeys = <String>{
        ..._catalogCodeKeys(variant.articleNo),
        ..._catalogCodeKeys(variant.profileNo),
      };
      return variantKeys.intersection(articleKeys).isNotEmpty;
    },
  );
}

Set<String> _catalogCodeKeys(String? raw) {
  final value = raw?.trim().toLowerCase();
  if (value == null || value.isEmpty) return const <String>{};
  final compact = value.replaceAll(RegExp(r'\s+'), '');
  final result = <String>{compact};
  final separator = compact.lastIndexOf(':');
  if (separator >= 0 && separator < compact.length - 1) {
    result.add(compact.substring(separator + 1));
  }
  return result;
}

class _CatalogNomenclatureMedia extends StatelessWidget {
  const _CatalogNomenclatureMedia({
    required this.item,
    required this.repository,
    this.variant,
    this.size = 40,
  });

  final CalculatorCatalogItemOption? item;
  final CalculatorCatalogVariantOption? variant;
  final AdminResourceRepository repository;
  final double size;

  @override
  Widget build(BuildContext context) {
    final catalogItem = item;
    if (catalogItem == null) {
      return _SectionPreviewPlaceholder(size: size);
    }
    return _CatalogOptionMediaPreview(
      item: catalogItem,
      variant: variant,
      repository: repository,
      size: size,
    );
  }
}

class _SetContentVisibleRow {
  const _SetContentVisibleRow({required this.itemIndex, required this.item});
  final int itemIndex;
  final CalculatorSetContentItem item;
}

bool _isManufacturingDepthSplitItem(CalculatorSetContentItem item) {
  final source = item.sourceComponent;
  final role =
      '${source['role'] ?? source['component_role'] ?? source['componentRole'] ?? ''}'
          .trim()
          .toLowerCase();
  return const {'beam', 'glass_list', 'side_glass_list'}.contains(role);
}

const _manufacturingFieldAllKey = 'all';

String _manufacturingFieldKey(String kind, int fieldIndex) =>
    '$kind:$fieldIndex';

String? _manufacturingFieldKindFromKey(String key) {
  if (key == _manufacturingFieldAllKey) return null;
  final separator = key.indexOf(':');
  if (separator <= 0) return null;
  final kind = key.substring(0, separator);
  return const {'glass', 'profiles'}.contains(kind) ? kind : null;
}

int? _manufacturingFieldIndexFromKey(String key) {
  final separator = key.indexOf(':');
  if (separator <= 0 || separator >= key.length - 1) return null;
  final value = int.tryParse(key.substring(separator + 1));
  return value != null && value > 0 ? value : null;
}

String? _manufacturingFieldKindForItem(CalculatorSetContentItem item) {
  final source = item.sourceComponent;
  final value =
      '${source['manufacturing_field_kind'] ?? source['manufacturingFieldKind'] ?? ''}'
          .trim()
          .toLowerCase();
  return const {'glass', 'profiles'}.contains(value) ? value : null;
}

int? _manufacturingFieldIndexForItem(CalculatorSetContentItem item) {
  final source = item.sourceComponent;
  final explicit = _intFromFlexible(
    source['manufacturing_field_index'] ?? source['manufacturingFieldIndex'],
  );
  return explicit != null && explicit > 0 ? explicit : null;
}

int _manufacturingFieldCountForKind(
  CalculatorSetContentTab tab,
  String kind,
) {
  var count = 1;
  if (kind == 'glass') {
    count = math.max(
      tab.geometryIntList('glass_depth_segment_lengths_mm').length,
      tab.geometryInt('glass_depth_field_count') ?? 1,
    ).toInt();
  } else if (kind == 'profiles') {
    final cuts = tab.geometryIntList('profile_cut_positions_mm');
    count = math.max(
      tab.geometryIntList('beam_segment_lengths_mm').length,
      cuts.isEmpty ? 1 : cuts.length + 1,
    ).toInt();
  }

  for (final item in tab.items) {
    final source = item.sourceComponent;
    final assignedKind = _manufacturingFieldKindForItem(item);
    final assignedCount = _intFromFlexible(
      source['manufacturing_field_count'] ?? source['manufacturingFieldCount'],
    );
    if ((assignedKind == null || assignedKind == kind) &&
        assignedCount != null &&
        assignedCount > count) {
      count = assignedCount;
    }
    if (kind == 'glass') {
      final glassCount = item.glassFieldCount;
      if (glassCount != null && glassCount > count) count = glassCount;
    } else if (kind == 'profiles' && _isManufacturingDepthSplitItem(item)) {
      final cutCount = item.cutGroupCount;
      if (cutCount != null && cutCount > count) count = cutCount;
      final splitCount = _intFromFlexible(
        source['split_count'] ?? source['splitCount'],
      );
      if (splitCount != null && splitCount > count) count = splitCount;
    }
  }
  return math.max(1, count).toInt();
}

List<String> _manufacturingFieldSelectionKeys(CalculatorSetContentTab tab) {
  final result = <String>[];
  for (final kind in const ['glass', 'profiles']) {
    final count = _manufacturingFieldCountForKind(tab, kind);
    if (count <= 1) continue;
    for (var index = 1; index <= count; index++) {
      result.add(_manufacturingFieldKey(kind, index));
    }
  }
  return result;
}

List<int> _manufacturingFieldLengths(
  CalculatorSetContentTab tab,
  String kind,
) {
  final count = _manufacturingFieldCountForKind(tab, kind);
  final values = tab.geometryIntList(
    kind == 'glass'
        ? 'glass_depth_segment_lengths_mm'
        : 'beam_segment_lengths_mm',
  );
  if (values.length == count && values.every((value) => value > 0)) {
    return values;
  }
  return List<int>.filled(count, 1, growable: false);
}

List<double>? _manufacturingFieldRange(
  CalculatorSetContentTab tab,
  String kind,
  int fieldIndex,
) {
  final lengths = _manufacturingFieldLengths(tab, kind);
  if (fieldIndex <= 0 || fieldIndex > lengths.length) return null;
  final total = lengths.fold<int>(0, (sum, value) => sum + value);
  if (total <= 0) return null;
  final before = lengths
      .take(fieldIndex - 1)
      .fold<int>(0, (sum, value) => sum + value);
  return [before / total, (before + lengths[fieldIndex - 1]) / total];
}

bool _manufacturingRangesOverlap(List<double>? left, List<double>? right) {
  if (left == null || right == null) return false;
  return math.min(left[1], right[1]) - math.max(left[0], right[0]) > 0.0001;
}

// A "+" copy without its own field assignment belongs to the manufacturing fields of its source row.
CalculatorSetContentItem? _manufacturingFieldSource(
  CalculatorSetContentTab tab,
  CalculatorSetContentItem item,
) {
  final sourceId = item.duplicateOf;
  if (sourceId == null || _manufacturingFieldIndexForItem(item) != null) return null;
  return tab.items
      .where((entry) => entry.duplicateOf == null && entry.identity == sourceId)
      .firstOrNull;
}

bool _itemBelongsToManufacturingField(
  CalculatorSetContentTab tab,
  CalculatorSetContentItem item,
  String kind,
  int fieldIndex,
) {
  final source = _manufacturingFieldSource(tab, item);
  if (source != null) return _itemBelongsToManufacturingField(tab, source, kind, fieldIndex);
  final assignedIndex = _manufacturingFieldIndexForItem(item);
  final assignedKind = _manufacturingFieldKindForItem(item);
  if (assignedIndex != null) {
    // Old saved manual rows have no kind because the previous UI used one
    // shared section index. Keep them visible for either compatible selector.
    return assignedIndex == fieldIndex &&
        (assignedKind == null || assignedKind == kind);
  }

  if (kind == 'glass') {
    final glassFieldIndex = item.glassFieldIndex;
    if (glassFieldIndex != null && glassFieldIndex > 0) {
      return glassFieldIndex == fieldIndex;
    }
    final glassFieldCount = item.glassFieldCount;
    if (glassFieldCount != null && glassFieldCount > 1) {
      // Components such as the glass-joint profile are calculated for the
      // complete set of glass depth fields and are shared by those fields.
      return fieldIndex <= glassFieldCount;
    }
    if (_isManufacturingDepthSplitItem(item)) {
      final profileFieldIndex = item.cutGroupIndex;
      final profileRange = profileFieldIndex != null && profileFieldIndex > 0
          ? _manufacturingFieldRange(tab, 'profiles', profileFieldIndex)
          : const <double>[0, 1];
      return _manufacturingRangesOverlap(
        _manufacturingFieldRange(tab, 'glass', fieldIndex),
        profileRange,
      );
    }
    return false;
  }

  if (kind == 'profiles') {
    if (_isManufacturingDepthSplitItem(item)) {
      final cutGroupIndex = item.cutGroupIndex;
      if (cutGroupIndex != null && cutGroupIndex > 0) {
        return cutGroupIndex == fieldIndex;
      }
      // Automatic equal splits are intentionally one aggregate BOM row. The
      // row therefore represents every generated profile field.
      return fieldIndex <= _manufacturingFieldCountForKind(tab, 'profiles');
    }
    final glassFieldIndex = item.glassFieldIndex;
    if (glassFieldIndex != null && glassFieldIndex > 0) {
      return _manufacturingRangesOverlap(
        _manufacturingFieldRange(tab, 'profiles', fieldIndex),
        _manufacturingFieldRange(tab, 'glass', glassFieldIndex),
      );
    }
    final glassFieldCount = item.glassFieldCount;
    if (glassFieldCount != null && glassFieldCount > 1) {
      return true;
    }
  }
  return false;
}

String? _manufacturingFieldLabelForItem(
  CalculatorSetContentTab tab,
  CalculatorSetContentItem item,
) {
  final source = _manufacturingFieldSource(tab, item);
  if (source != null) return _manufacturingFieldLabelForItem(tab, source);
  final assignedIndex = _manufacturingFieldIndexForItem(item);
  final assignedKind = _manufacturingFieldKindForItem(item);
  if (assignedIndex != null) {
    final count = _intFromFlexible(
          item.sourceComponent['manufacturing_field_count'] ??
              item.sourceComponent['manufacturingFieldCount'],
        ) ??
        (assignedKind == null
            ? 1
            : _manufacturingFieldCountForKind(tab, assignedKind));
    final label = assignedKind == 'profiles' ? 'Profile field' : 'Glass field';
    return '$label $assignedIndex/$count';
  }
  final glassFieldIndex = item.glassFieldIndex;
  if (glassFieldIndex != null && glassFieldIndex > 0) {
    return 'Glass field $glassFieldIndex/${item.glassFieldCount ?? _manufacturingFieldCountForKind(tab, 'glass')}';
  }
  if (_isManufacturingDepthSplitItem(item)) {
    final profileFieldIndex = item.cutGroupIndex;
    final profileCount = _manufacturingFieldCountForKind(tab, 'profiles');
    if (profileFieldIndex != null && profileFieldIndex > 0 && profileCount > 1) {
      return 'Profile field $profileFieldIndex/$profileCount';
    }
    final splitCount = _intFromFlexible(
      item.sourceComponent['split_count'] ?? item.sourceComponent['splitCount'],
    );
    if (splitCount != null && splitCount > 1) {
      return 'Profiles · $splitCount pieces';
    }
  }
  final glassFieldCount = item.glassFieldCount;
  if (glassFieldCount != null && glassFieldCount > 1) {
    return 'Shared across $glassFieldCount glass fields';
  }
  return null;
}

bool _metadataFlagEnabled(Object? value) {
  if (value is bool) return value;
  final normalized = '$value'.trim().toLowerCase();
  return normalized == 'true' || normalized == '1' || normalized == 'yes';
}

bool _showAccessoryInModuleSetContents(
  CalculatorContext contextData,
  CalculatorSetContentItem item,
) {
  final source = item.sourceComponent;
  if (_metadataFlagEnabled(
    source['show_in_module_set_contents'] ??
        source['showInModuleSetContents'],
  )) {
    return true;
  }

  final catalogItem = _catalogItemForSetContent(contextData, item);
  final rawAttributes = catalogItem?.raw['attributes_json'] ??
      catalogItem?.raw['attributesJson'];
  if (rawAttributes is! Map) return false;
  final attributes = Map<String, dynamic>.from(rawAttributes);
  return _metadataFlagEnabled(
    attributes['show_in_module_set_contents'] ??
        attributes['showInModuleSetContents'],
  );
}

List<_SetContentVisibleRow> _visibleSetContentRows(CalculatorContext contextData, CalculatorSetContentTab tab) {
  final rows = <_SetContentVisibleRow>[];
  for (var i = 0; i < tab.items.length; i++) {
    final item = tab.items[i];
    if (item.isDerivedOverride) continue;
    if (_isAccessorySetContentItem(contextData, item) &&
        !_showAccessoryInModuleSetContents(contextData, item)) {
      continue;
    }
    rows.add(_SetContentVisibleRow(itemIndex: i, item: item));
  }
  return rows;
}

// "Rinnenstöße und Pfosten". Rinnenstöße: every joint on a beam (numbered left to right along the gutter), every
// piece within the template limit (profileSplitThresholdMm); a beam is offered for a cut only between its
// neighbouring cuts. Pfosten: the supports at corners, Rinnenstöße and module joints are shown for information;
// each free post goes on a free beam or midway between two beams, between its neighbours, as the previews and the
// 3D model place it.
class _CutsAndPostsDialog extends StatefulWidget {
  const _CutsAndPostsDialog({
    required this.totalMm,
    required this.beamsMm,
    required this.maxPieceMm,
    required this.initialCutsMm,
    required this.onChanged,
    required this.onReset,
    required this.postPlan,
    required this.onPostsChanged,
  });

  final double totalMm;
  final List<double> beamsMm;
  final double maxPieceMm;
  final List<double> initialCutsMm;
  final ValueChanged<List<double>> onChanged;
  final VoidCallback onReset;
  final GeometryPreviewPostPlan Function() postPlan;
  final ValueChanged<List<CalculatorPostPosition>> onPostsChanged;

  @override
  State<_CutsAndPostsDialog> createState() => _CutsAndPostsDialogState();
}

class _CutsAndPostsDialogState extends State<_CutsAndPostsDialog> {
  late final List<double> _cuts = [...widget.initialCutsMm];

  int? _beamAt(double x) {
    final index = widget.beamsMm.indexWhere((beam) => (beam - x).abs() <= 2);
    return index < 0 ? null : index;
  }

  bool _fits(int cut, double x) {
    final previous = cut == 0 ? 0.0 : _cuts[cut - 1];
    final next = cut == _cuts.length - 1 ? widget.totalMm : _cuts[cut + 1];
    return x > previous + 1 &&
        x < next - 1 &&
        x - previous <= widget.maxPieceMm &&
        next - x <= widget.maxPieceMm;
  }

  // Free post [post] at plan.positions[position]; the other free posts keep their places.
  void _placePost(GeometryPreviewPostPlan plan, int post, int position) {
    widget.onPostsChanged([
      for (var i = 0; i < plan.free.length; i++) plan.positions[i == post ? position : plan.free[i]].$1,
    ]);
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final bounds = [0.0, ..._cuts, widget.totalMm];
    final theme = Theme.of(context);
    final note = theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    final plan = widget.postPlan();
    String side(String edge) => switch (edge) { 'front' => 'vorne', 'back' => 'hinten', _ => 'seitlich' };
    // "Sparren n" on a beam, "Mitte Sparren n–n+1" midway between two beams.
    String beam(double x) {
      final beams = plan.beamsMm;
      final index = beams.indexWhere((value) => (value - x).abs() < 1);
      var bay = -1;
      for (var i = 0; index < 0 && i + 1 < beams.length; i++) {
        if (((beams[i] + beams[i + 1]) / 2 - x).abs() < 1) bay = i;
      }
      final name = index >= 0 ? 'Sparren ${index + 1} · ' : (bay >= 0 ? 'Mitte Sparren ${bay + 1}–${bay + 2} · ' : '');
      return '$name${x.round()} mm';
    }

    // A position: vorne/hinten on a beam or bay centre (or still at its automatic place), seitlich under the
    // Statikträger.
    String place(int index) {
      final (position, name, _) = plan.positions[index];
      final where = position.edge == 'side'
          ? '$name · ${position.depthMm?.round()} mm von hinten'
          : (name.isEmpty ? beam(position.xMm) : '$name · ${position.xMm.round()} mm');
      return '${side(position.edge)} · $where';
    }

    // The positions free post [i] can take, in list order: its own and every one at least one glass pane from the
    // other free posts (fixed posts and the roof sides are already kept at that distance by the plan).
    List<int> choices(int i) => [
          for (var j = 0; j < plan.positions.length; j++)
            if (j == plan.free[i] ||
                ![
                  for (var k = 0; k < plan.free.length; k++)
                    if (k != i) plan.positions[plan.free[k]].$3,
                ].any((other) => (other - plan.positions[j].$3).distance < plan.paneMm))
              j,
        ];
    // The previous (-1) or next (1) entry of that list, null at its end.
    int? next(int i, int step) {
      final list = choices(i);
      final at = list.indexOf(plan.free[i]) + step;
      return at < 0 || at >= list.length ? null : list[at];
    }

    // Posts along the gutter side, then the rear and the sides, left to right: fixed ones as text, free ones with a
    // choice of every free position (front, free rear, sides) and arrows to the previous / next one of that list.
    final posts = <(String, double, Widget?, String?)>[
      for (final (kind, edge, x) in plan.fixed) (edge, x, null, '$kind · ${beam(x)}'),
      for (var i = 0; i < plan.free.length; i++)
        (
          plan.positions[plan.free[i]].$1.edge,
          plan.positions[plan.free[i]].$1.xMm,
          Row(
            children: [
              Expanded(
                child: DropdownButtonFormField<int>(
                  key: ValueKey('post-$i-${plan.free[i]}'),
                  initialValue: plan.free[i],
                  isExpanded: true,
                  decoration: const InputDecoration(isDense: true, labelText: 'Position'),
                  items: [for (final j in choices(i)) DropdownMenuItem(value: j, child: Text(place(j)))],
                  onChanged: (j) {
                    if (j != null) _placePost(plan, i, j);
                  },
                ),
              ),
              for (final (step, icon, tooltip) in const [
                (-1, Icons.chevron_left, 'Vorherige Position'),
                (1, Icons.chevron_right, 'Nächste Position'),
              ])
                IconButton(
                  tooltip: tooltip,
                  icon: Icon(icon),
                  onPressed: next(i, step) == null ? null : () => _placePost(plan, i, next(i, step)!),
                ),
            ],
          ),
          null,
        ),
    ]..sort((a, b) {
        const order = ['front', 'back', 'side'];
        final byEdge = order.indexOf(a.$1).compareTo(order.indexOf(b.$1));
        return byEdge != 0 ? byEdge : a.$2.compareTo(b.$2);
      });

    return AlertDialog(
      title: const Text('Rinnenstöße und Pfosten'),
      content: SizedBox(
        width: 560,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (_cuts.isNotEmpty) ...[
                Text('Rinnenstöße', style: theme.textTheme.titleSmall),
                const SizedBox(height: 4),
                Text(
                  'Jeder Rinnenstoß liegt auf einem Sparren (von links gezählt); jedes Rinnenstück bleibt höchstens '
                  '${widget.maxPieceMm.round()} mm lang. Unter jedem Rinnenstoß steht ein Pfosten, die freien Pfosten '
                  'werden neu verteilt.',
                  style: note,
                ),
                const SizedBox(height: 12),
                for (var cut = 0; cut < _cuts.length; cut++)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Row(
                      children: [
                        SizedBox(width: 120, child: Text('Rinnenstoß ${cut + 1}')),
                        Expanded(
                          child: DropdownButtonFormField<int>(
                            key: ValueKey('gutter-cut-$cut-${_cuts[cut]}'),
                            initialValue: _beamAt(_cuts[cut]),
                            isExpanded: true,
                            decoration: InputDecoration(
                              isDense: true,
                              labelText: 'Sparren',
                              helperText: _beamAt(_cuts[cut]) == null ? '${_cuts[cut].round()} mm: nicht auf einem Sparren' : null,
                            ),
                            items: [
                              for (var beam = 0; beam < widget.beamsMm.length; beam++)
                                if (_fits(cut, widget.beamsMm[beam]) || _beamAt(_cuts[cut]) == beam)
                                  DropdownMenuItem(
                                    value: beam,
                                    child: Text('Sparren ${beam + 1} · ${widget.beamsMm[beam].round()} mm'),
                                  ),
                            ],
                            onChanged: (beam) {
                              if (beam == null) return;
                              setState(() => _cuts[cut] = widget.beamsMm[beam]);
                              widget.onChanged(List.of(_cuts));
                            },
                          ),
                        ),
                      ],
                    ),
                  ),
                Text('Rinnenstücke: ${[
                  for (var i = 0; i + 1 < bounds.length; i++) '${(bounds[i + 1] - bounds[i]).round()} mm',
                ].join(' / ')}'),
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton(
                    onPressed: () {
                      widget.onReset();
                      Navigator.of(context).pop();
                    },
                    child: const Text('Rinnenstöße automatisch'),
                  ),
                ),
                const Divider(height: 24),
              ],
              Text('Pfosten', style: theme.textTheme.titleSmall),
              const SizedBox(height: 4),
              if (posts.isEmpty)
                Text('Keine Pfosten im Set.', style: note)
              else ...[
                Text(
                  'Pfosten an Ecken, Rinnenstößen und Modulstößen bleiben fest (nur zur Information). Freie Pfosten '
                  'stehen automatisch in gleichen Abständen. Von Hand steht ein freier Pfosten vorne oder '
                  '(freistehendes Dach) hinten auf einem freien Sparren oder mittig zwischen zwei Sparren, oder '
                  'seitlich unter dem Statikträger (nur mit Statikträger), mindestens eine Glasbreite vom Seitenrand '
                  'und von anderen Pfosten entfernt. Die Pfeile schieben ihn zur vorherigen bzw. nächsten Position der '
                  'Liste. Das Server-Bild folgt kurz nach jeder Änderung, das 3D-Modell nach dem Schließen.',
                  style: note,
                ),
                const SizedBox(height: 12),
                for (var n = 0; n < posts.length; n++)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Row(
                      children: [
                        SizedBox(width: 120, child: Text('Pfosten ${n + 1} · ${side(posts[n].$1)}')),
                        Expanded(child: posts[n].$3 ?? Text(posts[n].$4 ?? '', style: note)),
                      ],
                    ),
                  ),
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton(
                    onPressed: plan.manual
                        ? () {
                            widget.onPostsChanged(const []);
                            setState(() {});
                          }
                        : null,
                    child: const Text('Pfosten automatisch'),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        FilledButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Schließen'),
        ),
      ],
    );
  }
}

const _moduleEditorArticleNames = <String, String>{
  '15698': 'Träger',
  '15184': 'Glasleiste TD',
  '15189': 'Seitenglasleiste TD',
  '16912': 'Wand-/Rinnenblende TD',
};

class _ModuleEditorRow {
  const _ModuleEditorRow({
    required this.articleNo,
    required this.name,
    required this.available,
    required this.enabled,
    required this.quantity,
    required this.installedLengthMm,
    required this.calculatedQuantity,
    required this.calculatedInstalledLengthMm,
  });

  final String articleNo;
  final String name;
  final bool available;
  final bool enabled;
  final int quantity;
  final int installedLengthMm;
  final int calculatedQuantity;
  final int calculatedInstalledLengthMm;
}

/// Owns its own controllers so that they are disposed by the framework when the
/// dialog route is really unmounted. Disposing them right after
/// `await showDialog(...)` tore down controllers that the still-animating
/// `EditableText`s were using, which surfaced as an
/// `InheritedElement._dependents.isEmpty` assertion on the calculator page.
/// The dialog itself never touches the draft; it only returns the requested
/// changes through `Navigator.pop`.
class _ModuleComponentEditorDialog extends StatefulWidget {
  const _ModuleComponentEditorDialog({
    required this.moduleLabel,
    required this.rows,
  });

  final String moduleLabel;
  final List<_ModuleEditorRow> rows;

  @override
  State<_ModuleComponentEditorDialog> createState() =>
      _ModuleComponentEditorDialogState();
}

class _ModuleComponentEditorDialogState
    extends State<_ModuleComponentEditorDialog> {
  late final Map<String, TextEditingController> _quantityControllers;
  late final Map<String, TextEditingController> _lengthControllers;
  late final Map<String, bool> _included;
  final _dirty = <String>{};
  final _reset = <String>{};
  String? _validationMessage;

  @override
  void initState() {
    super.initState();
    _quantityControllers = {
      for (final row in widget.rows)
        row.articleNo: TextEditingController(text: '${row.quantity}'),
    };
    _lengthControllers = {
      for (final row in widget.rows)
        row.articleNo: TextEditingController(text: '${row.installedLengthMm}'),
    };
    _included = {for (final row in widget.rows) row.articleNo: row.enabled};
  }

  @override
  void dispose() {
    for (final controller in _quantityControllers.values) {
      controller.dispose();
    }
    for (final controller in _lengthControllers.values) {
      controller.dispose();
    }
    super.dispose();
  }

  void _markDirty(String articleNo) {
    _dirty.add(articleNo);
    _reset.remove(articleNo);
  }

  void _submit() {
    final result = <CalculatorSetContentArticleOverride>[];
    for (final row in widget.rows) {
      if (!_dirty.contains(row.articleNo)) continue;
      if (_reset.contains(row.articleNo)) {
        result.add(CalculatorSetContentArticleOverride.reset(row.articleNo));
        continue;
      }
      final quantity =
          int.tryParse(_quantityControllers[row.articleNo]!.text.trim());
      final lengthMm =
          int.tryParse(_lengthControllers[row.articleNo]!.text.trim());
      final included = _included[row.articleNo] ?? false;
      if (included &&
          (quantity == null ||
              quantity < 1 ||
              lengthMm == null ||
              lengthMm < 1)) {
        setState(() {
          _validationMessage =
              'Enabled components require a positive integer quantity and installed length.';
        });
        return;
      }
      result.add(
        CalculatorSetContentArticleOverride(
          articleNo: row.articleNo,
          quantity: quantity ?? row.quantity,
          installedLengthMm: lengthMm ?? row.installedLengthMm,
          enabled: included,
        ),
      );
    }
    Navigator.of(context).pop(result);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text('Ändern · ${widget.moduleLabel}'),
      content: SizedBox(
        width: 720,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 520),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text(
                  'The same overrides are stored in Set Contents. Changes to 15698 recalculate dependent profiles, glass and Markise unless a dependent article has its own override.',
                ),
                const SizedBox(height: 12),
                const Row(
                  children: [
                    SizedBox(width: 44),
                    SizedBox(width: 88, child: Text('Article')),
                    Expanded(child: Text('Component')),
                    SizedBox(width: 96, child: Text('Qty')),
                    SizedBox(width: 12),
                    SizedBox(width: 132, child: Text('Installed length')),
                    SizedBox(width: 48),
                  ],
                ),
                const Divider(),
                for (final row in widget.rows)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Row(
                      children: [
                        SizedBox(
                          width: 44,
                          child: Checkbox(
                            value: _included[row.articleNo] ?? false,
                            onChanged: !row.available
                                ? null
                                : (value) => setState(() {
                                      _included[row.articleNo] = value ?? false;
                                      _markDirty(row.articleNo);
                                    }),
                          ),
                        ),
                        SizedBox(width: 88, child: Text(row.articleNo)),
                        Expanded(
                          child: Text(
                            row.available
                                ? row.name
                                : '${row.name} · not calculated',
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        SizedBox(
                          width: 96,
                          child: TextField(
                            controller: _quantityControllers[row.articleNo],
                            enabled: row.available &&
                                (_included[row.articleNo] ?? false),
                            keyboardType: TextInputType.number,
                            decoration: const InputDecoration(isDense: true),
                            onChanged: (_) => _markDirty(row.articleNo),
                          ),
                        ),
                        const SizedBox(width: 12),
                        SizedBox(
                          width: 132,
                          child: TextField(
                            controller: _lengthControllers[row.articleNo],
                            enabled: row.available &&
                                (_included[row.articleNo] ?? false),
                            keyboardType: TextInputType.number,
                            decoration: const InputDecoration(
                              isDense: true,
                              suffixText: 'mm',
                            ),
                            onChanged: (_) => _markDirty(row.articleNo),
                          ),
                        ),
                        SizedBox(
                          width: 48,
                          child: IconButton(
                            tooltip: 'Reset to automatic values',
                            onPressed: !row.available
                                ? null
                                : () => setState(() {
                                      _quantityControllers[row.articleNo]!
                                          .text = '${row.calculatedQuantity}';
                                      _lengthControllers[row.articleNo]!.text =
                                          '${row.calculatedInstalledLengthMm}';
                                      _included[row.articleNo] = true;
                                      _dirty.add(row.articleNo);
                                      _reset.add(row.articleNo);
                                    }),
                            icon: const Icon(Icons.restart_alt, size: 20),
                          ),
                        ),
                      ],
                    ),
                  ),
                if (_validationMessage != null) ...[
                  const SizedBox(height: 8),
                  Text(
                    _validationMessage!,
                    style:
                        TextStyle(color: Theme.of(context).colorScheme.error),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _submit,
          child: const Text('Apply'),
        ),
      ],
    );
  }
}

num _moduleEditorSourceNumber(
  CalculatorSetContentItem item,
  String snakeKey,
  String camelKey,
  num fallback,
) {
  final raw = item.sourceComponent[snakeKey] ?? item.sourceComponent[camelKey];
  return raw is num ? raw : num.tryParse('$raw') ?? fallback;
}

bool _moduleEditorItemMatchesArticle(
  CalculatorSetContentItem item,
  String articleNo,
) {
  final wanted = _catalogCodeKeys(articleNo);
  final actual = <String>{
    ..._catalogCodeKeys(item.articleNo),
    ..._catalogCodeKeys(item.profileNo),
    ..._catalogCodeKeys(item.baseCode),
  };
  return wanted.intersection(actual).isNotEmpty;
}

List<_ModuleEditorRow> _moduleEditorRowsForTab(CalculatorSetContentTab tab) {
  return [
    for (final entry in _moduleEditorArticleNames.entries)
      () {
        final items = tab.items
            .where(
              (item) => item.isCalculated &&
                  _moduleEditorItemMatchesArticle(item, entry.key),
            )
            .toList(growable: false);
        if (items.isEmpty) {
          return _ModuleEditorRow(
            articleNo: entry.key,
            name: entry.value,
            available: false,
            enabled: false,
            quantity: 0,
            installedLengthMm: 0,
            calculatedQuantity: 0,
            calculatedInstalledLengthMm: 0,
          );
        }
        final first = items.first;
        final splitCount = math.max(
          1,
          _moduleEditorSourceNumber(
            first,
            'split_count',
            'splitCount',
            1,
          ).round(),
        ).toInt();
        final cutGroupCount = math.max(
          1,
          _moduleEditorSourceNumber(
            first,
            'cut_group_count',
            'cutGroupCount',
            1,
          ).round(),
        ).toInt();
        final quantity = cutGroupCount > 1
            ? first.quantity.round()
            : (first.quantity / splitCount).round();
        final calculatedQuantity = cutGroupCount > 1
            ? (first.calculatedQuantity ?? first.quantity).round()
            : ((first.calculatedQuantity ?? first.quantity) / splitCount)
                .round();
        final installedLength = cutGroupCount > 1
            ? items.fold<int>(
                0,
                (sum, item) => sum + (item.lengthMm ?? 0).round(),
              )
            : ((first.lengthMm ?? first.installedLengthMm ?? 1) * splitCount)
                .round();
        final calculatedInstalledLength =
            (first.installedLengthMm ??
                    ((first.calculatedLengthMm ?? first.lengthMm ?? 1) *
                        splitCount))
                .round();
        return _ModuleEditorRow(
          articleNo: entry.key,
          name: first.name ?? entry.value,
          available: true,
          enabled: items.any((item) => item.enabled),
          quantity: math.max(1, quantity).toInt(),
          installedLengthMm: math.max(1, installedLength).toInt(),
          calculatedQuantity: math.max(1, calculatedQuantity).toInt(),
          calculatedInstalledLengthMm:
              math.max(1, calculatedInstalledLength).toInt(),
        );
      }(),
  ];
}

/// Colour of the include/exclude check of a Set Contents or Accessory row:
/// grey when the row is excluded from the calculation, red while entered values
/// are not saved yet, yellow when a saved manual value is active.
Color _rowStateIconColor(
  BuildContext context, {
  required bool enabled,
  required bool hasManualValue,
  bool hasPendingEdit = false,
}) {
  final colorScheme = Theme.of(context).colorScheme;
  if (!enabled) return colorScheme.onSurfaceVariant;
  if (hasPendingEdit) return colorScheme.error;
  if (hasManualValue) return Colors.amber.shade700;
  return colorScheme.primary;
}

class _SetContentTabTable extends StatefulWidget {
  const _SetContentTabTable({
    required this.contextData,
    required this.mediaRepository,
    required this.tab,
    required this.tabIndex,
    required this.diagnostics,
    required this.onCommitItemValues,
    required this.onToggleItem,
    required this.onDeleteManual,
    required this.onDuplicateItem,
    required this.onResetItem,
    required this.onEditModuleComponents,
    required this.onEditCutsAndPosts,
    required this.wallGutterBlendeRulesEnabled,
    required this.onWallGutterBlendeRulesChanged,
    required this.onAddManual,
    required this.selectedManufacturingFieldKey,
    required this.onManufacturingFieldSelected,
  });

  static const _mediaWidth = 48.0;
  static const _profileWidth = 76.0;
  static const _qtyWidth = 88.0;
  static const _unitWidth = 58.0;
  static const _lengthWidth = 116.0;
  static const _stateWidth = 132.0;
  static const _actionsWidth = 128.0;
  static const _columnGap = 12.0;

  final CalculatorContext contextData;
  final AdminResourceRepository mediaRepository;
  final CalculatorSetContentTab tab;
  final int tabIndex;
  final List<Map<String, dynamic>> diagnostics;
  final void Function(
    int itemIndex, {
    num? quantity,
    num? lengthMm,
    bool updateLength,
  }) onCommitItemValues;
  final void Function(int itemIndex) onToggleItem;
  final void Function(int itemIndex) onDeleteManual;
  // "+": the row is copied as a manual component directly below it.
  final void Function(int itemIndex) onDuplicateItem;
  final void Function(int itemIndex) onResetItem;
  final VoidCallback onEditModuleComponents;
  // "Rinnenstöße und Pfosten": Rinne cut points (with ≥ 2 pieces) and the free posts.
  final VoidCallback onEditCutsAndPosts;
  final bool wallGutterBlendeRulesEnabled;
  final ValueChanged<bool> onWallGutterBlendeRulesChanged;
  final VoidCallback onAddManual;
  final String selectedManufacturingFieldKey;
  final ValueChanged<String?> onManufacturingFieldSelected;

  @override
  State<_SetContentTabTable> createState() => _SetContentTabTableState();
}

class _SetContentTabTableState extends State<_SetContentTabTable> {
  final _scrollController = ScrollController();

  /// Buffered field text per row, keyed by the row identity. Typing only fills
  /// these maps, so neither the draft nor the server is touched until the row
  /// is saved explicitly.
  final _pendingQuantity = <String, String>{};
  final _pendingLength = <String, String>{};

  /// Rows switched into manual edit mode locally. Marking a row as overridden
  /// in the draft used to cost a full server round trip without changing a
  /// single value, so the edit mode is kept in the UI until a value is saved.
  final _editingRows = <String>{};
  String? _focusedRowIdentity;

  bool _hasPendingEdit(String identity) =>
      _pendingQuantity.containsKey(identity) ||
      _pendingLength.containsKey(identity);

  bool _isRowEditable(CalculatorSetContentItem item, String identity) =>
      item.isManual || item.isOverridden || _editingRows.contains(identity);

  String _itemIdentity(CalculatorSetContentItem item, int index) =>
      item.segmentId ??
      '${item.catalogItemId}:${item.catalogVariantId ?? ''}:${item.articleNo ?? ''}:$index';

  void _setPendingValue(
    Map<String, String> target,
    String identity,
    String value,
  ) {
    setState(() => target[identity] = value);
  }

  void _setRowFocus(String identity, bool hasFocus) {
    final next = hasFocus
        ? identity
        : (_focusedRowIdentity == identity ? null : _focusedRowIdentity);
    if (next == _focusedRowIdentity) return;
    setState(() => _focusedRowIdentity = next);
  }

  void _commitRow(int index, CalculatorSetContentItem item, String identity) {
    final quantityText = _pendingQuantity.remove(identity);
    final lengthText = _pendingLength.remove(identity);
    _editingRows.remove(identity);
    if (_focusedRowIdentity == identity) _focusedRowIdentity = null;

    final quantity = quantityText == null
        ? null
        : num.tryParse(quantityText.trim().replaceAll(',', '.'));
    final lengthMm = lengthText == null
        ? null
        : num.tryParse(lengthText.trim().replaceAll(',', '.'));
    final nextQuantity = quantity ?? item.quantity;
    final quantityChanged = quantityText != null && nextQuantity != item.quantity;
    final lengthChanged = lengthText != null && lengthMm != item.lengthMm;

    setState(() {});
    // Saving values that are identical to the stored ones must not mark the row
    // as overridden and must not trigger a recalculation.
    if (!quantityChanged && !lengthChanged) return;
    widget.onCommitItemValues(
      index,
      quantity: quantityChanged ? nextQuantity : null,
      lengthMm: lengthChanged ? lengthMm : null,
      updateLength: lengthChanged,
    );
  }

  void _discardRowEdits(String identity) {
    if (!_hasPendingEdit(identity) && !_editingRows.contains(identity)) return;
    setState(() {
      _pendingQuantity.remove(identity);
      _pendingLength.remove(identity);
      _editingRows.remove(identity);
    });
  }

  @override
  void didUpdateWidget(covariant _SetContentTabTable oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Drafts belong to rows, not to the focused field. Keep them when another
    // row is saved or the preview refreshes; discard only removed rows/tabs.
    final identities = <String>{
      if (oldWidget.tab.id == widget.tab.id)
        for (var index = 0; index < widget.tab.items.length; index++)
          _itemIdentity(widget.tab.items[index], index),
    };
    _pendingQuantity.removeWhere((identity, _) => !identities.contains(identity));
    _pendingLength.removeWhere((identity, _) => !identities.contains(identity));
    _editingRows.removeWhere((identity) => !identities.contains(identity));
    if (!identities.contains(_focusedRowIdentity)) _focusedRowIdentity = null;
    final selectionKeys = _manufacturingFieldSelectionKeys(widget.tab);
    if (widget.selectedManufacturingFieldKey != _manufacturingFieldAllKey &&
        !selectionKeys.contains(widget.selectedManufacturingFieldKey)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) widget.onManufacturingFieldSelected(_manufacturingFieldAllKey);
      });
    }
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final allRows = _visibleSetContentRows(widget.contextData, widget.tab);
    final selectionKeys = _manufacturingFieldSelectionKeys(widget.tab);
    final selectedKey = widget.selectedManufacturingFieldKey == _manufacturingFieldAllKey ||
            selectionKeys.contains(widget.selectedManufacturingFieldKey)
        ? widget.selectedManufacturingFieldKey
        : _manufacturingFieldAllKey;
    final selectedKind = _manufacturingFieldKindFromKey(selectedKey);
    final selectedFieldIndex = _manufacturingFieldIndexFromKey(selectedKey);
    final rows = selectedKind == null || selectedFieldIndex == null
        ? allRows
        : allRows
            .where(
              (row) => _itemBelongsToManufacturingField(
                widget.tab,
                row.item,
                selectedKind,
                selectedFieldIndex,
              ),
            )
            .toList(growable: false);
    return Card(
      margin: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    '${widget.tab.label} · ${rows.where((row) => row.item.isCalculated).length} calculated · ${rows.where((row) => row.item.isManual).length} manual',
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                ),
                if (selectionKeys.isNotEmpty) ...[
                  const SizedBox(width: 12),
                  SizedBox(
                    width: 390,
                    child: DropdownButtonFormField<String>(
                      key: ValueKey(
                        'manufacturing-field-filter-${widget.tabIndex}-${selectionKeys.join('-')}-$selectedKey',
                      ),
                      initialValue: selectedKey,
                      isExpanded: true,
                      decoration: const InputDecoration(
                        labelText: 'Manufacturing split fields',
                        isDense: true,
                      ),
                      items: _manufacturingFieldOptions(allRows),
                      onChanged: widget.onManufacturingFieldSelected,
                    ),
                  ),
                ],
                const SizedBox(width: 8),
                Tooltip(
                  message:
                      'Händlerregel aus dem alten Konfig: für die Händler in Parameters → wallGutterBlendeSinglePerBayOrganizationIds '
                      '(VD Assamstadt, Alexklusiv) bekommt dieses Modul 1 Stk. 16912 je Glasfeld statt 2. '
                      'Für andere Händler und bei "16912 als Langmaß" ohne Wirkung.',
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Switch.adaptive(
                        value: widget.wallGutterBlendeRulesEnabled,
                        onChanged: widget.onWallGutterBlendeRulesChanged,
                      ),
                      const Text('16912 · 1 Stk./Glasfeld'),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                IconButton.filledTonal(
                  onPressed: widget.onEditCutsAndPosts,
                  tooltip: 'Rinnenstöße und Pfosten',
                  icon: const Icon(Icons.view_week_outlined, size: 18),
                ),
                const SizedBox(width: 8),
                IconButton.filledTonal(
                  onPressed: widget.onEditModuleComponents,
                  tooltip: 'Ändern',
                  icon: const Icon(Icons.edit_note, size: 18),
                ),
                const SizedBox(width: 8),
                IconButton.filledTonal(
                  onPressed: widget.onAddManual,
                  tooltip: 'Manual component',
                  icon: const Icon(Icons.add, size: 18),
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          SizedBox(height: 34, child: _header(context)),
          const Divider(height: 1),
          if (rows.isEmpty)
            Expanded(
              child: Center(
                child: Text(
                  selectedKind == null || selectedFieldIndex == null
                      ? 'No calculated or manual profile segments in this module.'
                      : 'No components intersect the selected ${selectedKind == 'glass' ? 'glass' : 'profile'} field $selectedFieldIndex.',
                ),
              ),
            )
          else
            Expanded(
              child: Scrollbar(
                controller: _scrollController,
                thumbVisibility: true,
                trackVisibility: true,
                child: ListView.separated(
                  controller: _scrollController,
                  itemCount: rows.length,
                  separatorBuilder: (_, __) => const Divider(height: 1),
                  itemBuilder: (context, index) => _row(context, rows[index]),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _header(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        child: Row(
          children: [
            _fixed(context, const Text('Media'), _SetContentTabTable._mediaWidth, true),
            _gap(),
            _fixed(context, const Text('Profile'), _SetContentTabTable._profileWidth, true),
            _gap(),
            _expanded(context, const Text('Name / source'), true),
            _gap(),
            _fixed(context, const Text('Qty'), _SetContentTabTable._qtyWidth, true),
            _gap(),
            _fixed(context, const Text('Unit'), _SetContentTabTable._unitWidth, true),
            _gap(),
            _fixed(context, const Text('Cut length'), _SetContentTabTable._lengthWidth, true),
            _gap(),
            _fixed(context, const Text('Stock / state'), _SetContentTabTable._stateWidth, true),
            _gap(),
            const SizedBox(width: _SetContentTabTable._actionsWidth),
          ],
        ),
      );

  Widget _row(BuildContext context, _SetContentVisibleRow visible) {
    final item = visible.item;
    final index = visible.itemIndex;
    // Every calculated article may be overridden; derived accessories follow the effective values.
    final canOverrideCalculated = item.isCalculated;
    final itemIdentity = _itemIdentity(item, index);
    final editable = item.isManual ||
        (canOverrideCalculated && _isRowEditable(item, itemIdentity));
    final hasPendingEdit = _hasPendingEdit(itemIdentity);
    final showSaveAction =
        editable && (hasPendingEdit || _focusedRowIdentity == itemIdentity);
    final manualIndex = widget.tab.items.take(index).where((entry) => entry.enabled && entry.isManual).length;
    final diagnostic = item.isManual && manualIndex < widget.diagnostics.length ? widget.diagnostics[manualIndex] : null;
    final amount = _num(diagnostic?['amount']);
    final colorScheme = Theme.of(context).colorScheme;
    final duplicateOf = item.duplicateOf ?? '';
    final sourceLabel = item.isCalculated
        ? (item.overrideState == 'excluded'
            ? 'Calculated · excluded'
            : item.isOverridden
                ? 'Calculated · overridden'
                : 'Calculated · automatic')
        : duplicateOf.isNotEmpty
            ? 'Manual · copy of $duplicateOf'
            : 'Manual component';
    final productionLabel = _manufacturingFieldLabelForItem(widget.tab, item);
    // Manual rows: amber bar on the left (same amber as the manual-value icons) and a "Manual" chip.
    final manualColor = Colors.amber.shade700;

    return AnimatedContainer(
      duration: const Duration(milliseconds: 140),
      decoration: BoxDecoration(
        color: item.enabled ? Colors.transparent : colorScheme.surfaceContainerHighest.withValues(alpha: 0.55),
        border: item.isManual ? Border(left: BorderSide(color: manualColor, width: 3)) : null,
      ),
      padding: EdgeInsets.fromLTRB(item.isManual ? 5 : 8, 5, 8, 5),
      child: Row(
        children: [
          _fixed(
            context,
            _CatalogNomenclatureMedia(
              item: _catalogItemForSetContent(widget.contextData, item),
              repository: widget.mediaRepository,
            ),
            _SetContentTabTable._mediaWidth,
          ),
          _gap(),
          _fixed(context, Text(item.profileNo ?? item.articleNo ?? item.baseCode ?? '—'), _SetContentTabTable._profileWidth),
          _gap(),
          _expanded(
            context,
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        item.name ?? 'Component',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: item.enabled && item.overrideState != 'excluded'
                            ? null
                            : const TextStyle(decoration: TextDecoration.lineThrough),
                      ),
                    ),
                    if (item.isManual) ...[
                      const SizedBox(width: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                        decoration: BoxDecoration(
                          color: manualColor.withValues(alpha: 0.12),
                          border: Border.all(color: manualColor.withValues(alpha: 0.6)),
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: Text(
                          'Manual',
                          style: Theme.of(context).textTheme.labelSmall?.copyWith(color: manualColor, fontWeight: FontWeight.w600),
                        ),
                      ),
                    ],
                  ],
                ),
                Text(
                  // The segment id of a manual row is an internal random key, so only calculated ids are shown.
                  [sourceLabel, if (productionLabel != null) productionLabel, if (item.segmentId != null && !item.isManual) item.segmentId!].join(' · '),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(color: colorScheme.onSurfaceVariant),
                ),
              ],
            ),
          ),
          _gap(),
          _fixed(
            context,
            _StableNumberField(
              key: ValueKey('set-qty-${widget.tabIndex}-$itemIdentity'),
              value: _pendingQuantity[itemIdentity] ?? _formatInputQuantity(item.quantity),
              enabled: item.enabled && editable,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: const InputDecoration(isDense: true),
              onChanged: (value) =>
                  _setPendingValue(_pendingQuantity, itemIdentity, value),
              onFocusChanged: (hasFocus) =>
                  _setRowFocus(itemIdentity, hasFocus),
            ),
            _SetContentTabTable._qtyWidth,
          ),
          _gap(),
          _fixed(context, Text(_formatUnitLabel(item.salesUnitCode ?? item.unitCode ?? 'piece')), _SetContentTabTable._unitWidth),
          _gap(),
          _fixed(
            context,
            item.isProfile
                ? _StableNumberField(
                    key: ValueKey('set-length-${widget.tabIndex}-$itemIdentity'),
                    value: _pendingLength[itemIdentity] ??
                        (item.lengthMm == null ? '' : _formatDecimalNumber(item.lengthMm!)),
                    enabled: item.enabled && editable,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    decoration: const InputDecoration(isDense: true, suffixText: 'mm'),
                    onChanged: (value) =>
                        _setPendingValue(_pendingLength, itemIdentity, value),
                    onFocusChanged: (hasFocus) =>
                        _setRowFocus(itemIdentity, hasFocus),
                  )
                : Text(_formatLengthMm(item.lengthMm) ?? '—'),
            _SetContentTabTable._lengthWidth,
          ),
          _gap(),
          _fixed(
            context,
            item.isCalculated
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(item.stockLengthMm == null ? 'Stock —' : 'Stock ${item.stockLengthMm} mm'),
                      Text('Base / delta', style: Theme.of(context).textTheme.labelSmall),
                    ],
                  )
                : Text(diagnostic?['set_netted'] == true
                    ? 'Set delta'
                    : amount != 0 ? _moneyFormat.format(amount) : 'Manual'),
            _SetContentTabTable._stateWidth,
          ),
          _gap(),
          SizedBox(
            width: _SetContentTabTable._actionsWidth,
            child: Row(
              children: [
                IconButton(
                  tooltip: 'Duplicate as manual component',
                  onPressed: item.catalogItemId.isEmpty
                      ? null
                      : () => widget.onDuplicateItem(index),
                  icon: const Icon(Icons.add, size: 20),
                ),
                if (showSaveAction)
                  IconButton(
                    tooltip: 'Save the entered values and recalculate',
                    onPressed: () => _commitRow(index, item, itemIdentity),
                    icon: const Icon(Icons.save_outlined, size: 20),
                    color: colorScheme.primary,
                  )
                else if (item.isManual)
                  IconButton(
                    tooltip: 'Delete manual component',
                    onPressed: () => widget.onDeleteManual(index),
                    icon: const Icon(Icons.delete_outline, size: 20),
                  )
                else if (canOverrideCalculated)
                  IconButton(
                    tooltip: item.isOverridden ? 'Reset to calculated values' : 'Override calculated values',
                    onPressed: item.isOverridden
                        ? () {
                            _discardRowEdits(itemIdentity);
                            widget.onResetItem(index);
                          }
                        : () => setState(() => _editingRows.add(itemIdentity)),
                    icon: Icon(item.isOverridden ? Icons.restart_alt : Icons.edit_outlined, size: 20),
                  )
                else
                  const SizedBox(width: 40),
                IconButton(
                  tooltip: item.enabled ? 'Exclude segment' : 'Include segment',
                  onPressed: () {
                    _discardRowEdits(itemIdentity);
                    widget.onToggleItem(index);
                  },
                  icon: Icon(item.enabled ? Icons.check_circle_outline : Icons.remove_circle_outline, size: 20),
                  color: _rowStateIconColor(
                    context,
                    enabled: item.enabled && item.overrideState != 'excluded',
                    hasManualValue: item.isOverridden || item.isManual,
                    hasPendingEdit: hasPendingEdit,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _gap() => const SizedBox(width: _SetContentTabTable._columnGap);

  List<DropdownMenuItem<String>> _manufacturingFieldOptions(
    List<_SetContentVisibleRow> allRows,
  ) {
    String fieldLabel(String kind, int fieldIndex) {
      final count = _manufacturingFieldCountForKind(widget.tab, kind);
      final values = widget.tab.geometryIntList(
        kind == 'glass'
            ? 'glass_depth_segment_lengths_mm'
            : 'beam_segment_lengths_mm',
      );
      final length = fieldIndex > 0 && fieldIndex <= values.length
          ? '${values[fieldIndex - 1]} mm'
          : 'length —';
      final componentCount = allRows
          .where(
            (row) => _itemBelongsToManufacturingField(
              widget.tab,
              row.item,
              kind,
              fieldIndex,
            ),
          )
          .length;
      final title = kind == 'glass' ? 'Glass field' : 'Profile field';
      return '$title $fieldIndex/$count · $length · $componentCount component${componentCount == 1 ? '' : 's'}';
    }

    final items = <DropdownMenuItem<String>>[
      DropdownMenuItem<String>(
        value: _manufacturingFieldAllKey,
        child: Text(
          'All manufacturing fields · ${allRows.length} components',
          overflow: TextOverflow.ellipsis,
        ),
      ),
    ];
    for (final kind in const ['glass', 'profiles']) {
      final count = _manufacturingFieldCountForKind(widget.tab, kind);
      if (count <= 1) continue;
      for (var fieldIndex = 1; fieldIndex <= count; fieldIndex++) {
        items.add(
          DropdownMenuItem<String>(
            value: _manufacturingFieldKey(kind, fieldIndex),
            child: Text(
              fieldLabel(kind, fieldIndex),
              overflow: TextOverflow.ellipsis,
            ),
          ),
        );
      }
    }
    return items;
  }

  Widget _fixed(BuildContext context, Widget child, double width, [bool header = false]) => SizedBox(
        width: width,
        child: DefaultTextStyle.merge(
          style: header ? Theme.of(context).textTheme.labelSmall?.copyWith(fontWeight: FontWeight.w700) : Theme.of(context).textTheme.bodySmall,
          child: child,
        ),
      );

  Widget _expanded(BuildContext context, Widget child, [bool header = false]) => Expanded(
        flex: 5,
        child: DefaultTextStyle.merge(
          style: header ? Theme.of(context).textTheme.labelSmall?.copyWith(fontWeight: FontWeight.w700) : Theme.of(context).textTheme.bodySmall,
          child: child,
        ),
      );
}

bool _isAccessorySetContentItem(CalculatorContext contextData, CalculatorSetContentItem item) {
  final catalogItem = contextData.optionCatalogItems
      .where((entry) => entry.id == item.catalogItemId)
      .cast<CalculatorCatalogItemOption?>()
      .firstOrNull;
  final itemTypeCode = (item.itemTypeCode ?? catalogItem?.itemTypeCode ?? '').trim().toLowerCase();
  return itemTypeCode == 'accessory' || itemTypeCode.contains('accessory');
}

class _AccessoryStep extends StatefulWidget {
  const _AccessoryStep({
    required this.contextData,
    required this.draft,
    required this.notifier,
    required this.derivedAccessories,
    required this.derivedDiagnostics,
    required this.manualDiagnostics,
    required this.mediaRepository,
    required this.weights,
    required this.onFastenersPressed,
  });

  final CalculatorContext contextData;
  final CalculatorDraft draft;
  final CalculatorDraftNotifier notifier;
  final List<Map<String, dynamic>> derivedAccessories;
  final List<Map<String, dynamic>> derivedDiagnostics;
  final List<Map<String, dynamic>> manualDiagnostics;
  final AdminResourceRepository mediaRepository;
  final Map<String, dynamic> weights;
  final VoidCallback onFastenersPressed;

  @override
  State<_AccessoryStep> createState() => _AccessoryStepState();
}

class _AccessoryStepState extends State<_AccessoryStep> {
  // Keep drafts across scrolling/reordering and temporary preview reloads.
  final _pendingQuantity = <String, String>{};

  @override
  Widget build(BuildContext context) {
    final lines = _accessoryDisplayLines(
      widget.contextData,
      widget.draft,
      widget.derivedAccessories,
      widget.derivedDiagnostics,
      widget.manualDiagnostics,
    );
    final totalAmount = lines.fold<num>(0, (sum, line) => sum + line.amount);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(child: Text('Accessory / Derived Zubehör', style: Theme.of(context).textTheme.titleMedium)),
            const SizedBox(width: 12),
            FilledButton.tonal(onPressed: widget.onFastenersPressed, child: const Text('+ Fasteners')),
          ],
        ),
        const SizedBox(height: 8),
        const Text(
          'Required accessories are recalculated from the effective profile BOM after segment overrides: PVC fittings from PVC pipes, stopplates from beams, wall seal from wall-profile metres and glass seal from beam, glass-list, side-list, gutter and wall-profile lengths. Manual accessory items remain separate.',
        ),
        const SizedBox(height: 12),
        if (lines.isEmpty)
          const _HintCard(
            icon: Icons.build_outlined,
            title: 'No derived accessories',
            text: 'Complete Dimensions and Set contents first. Derived accessories appear as soon as the effective BOM contains their source profiles.',
          )
        else ...[
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _InfoChip(label: 'Derived', value: '${lines.where((line) => line.isDerived).length}'),
              _InfoChip(label: 'Manual', value: '${lines.where((line) => !line.isDerived).length}'),
              _InfoChip(label: 'Priced', value: '${lines.where((line) => line.hasAmount).length}'),
              _InfoChip(label: 'Cost', value: totalAmount == 0 ? '—' : _moneyFormat.format(totalAmount)),
              if (widget.weights.isNotEmpty)
                _InfoChip(label: 'Weight', value: _weightText(widget.weights, 'accessories_kg', 'accessories_complete')),
            ],
          ),
          const SizedBox(height: 12),
          Expanded(
            child: Card(
              margin: EdgeInsets.zero,
              child: Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                    child: Row(
                      children: [
                        const SizedBox(width: 48, child: Text('Media')),
                        const SizedBox(width: 10),
                        const SizedBox(width: 84, child: Text('Article')),
                        const Expanded(child: Text('Name / source')),
                        const SizedBox(width: 90, child: Text('Qty')),
                        const SizedBox(width: 12),
                        const SizedBox(width: 70, child: Text('Unit')),
                        const SizedBox(width: 100, child: Text('Price')),
                        const SizedBox(width: 40),
                        const SizedBox(width: 40),
                      ],
                    ),
                  ),
                  const Divider(height: 1),
                  Expanded(
                    child: ListView.separated(
                      itemCount: lines.length,
                      separatorBuilder: (_, __) => const Divider(height: 1),
                      itemBuilder: (context, index) => _AccessoryDisplayRow(
                        key: ValueKey(lines[index].identity),
                        contextData: widget.contextData,
                        mediaRepository: widget.mediaRepository,
                        line: lines[index],
                        pendingQuantity: _pendingQuantity,
                        onQuantityChanged: (quantity) {
                          final line = lines[index];
                          if (line.isDerived) {
                            widget.notifier.upsertDerivedAccessoryOverride(
                              line.raw,
                              quantity,
                              line.enabled,
                              orderIndex: line.orderIndex,
                            );
                          } else if (line.tabIndex != null && line.itemIndex != null) {
                            widget.notifier.updateSetContentItemQuantity(line.tabIndex!, line.itemIndex!, quantity);
                          }
                        },
                        onToggle: () {
                          final line = lines[index];
                          if (line.isDerived) {
                            widget.notifier.upsertDerivedAccessoryOverride(
                              line.raw,
                              line.quantity,
                              !line.enabled,
                              orderIndex: line.orderIndex,
                            );
                          } else if (line.tabIndex != null && line.itemIndex != null) {
                            widget.notifier.toggleSetContentItemEnabled(line.tabIndex!, line.itemIndex!);
                          }
                        },
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ],
    );
  }
}

class _AccessoryDisplayLine {
  const _AccessoryDisplayLine({
    required this.identity,
    required this.raw,
    required this.name,
    required this.articleNo,
    required this.quantity,
    required this.unitCode,
    required this.sourceText,
    required this.isDerived,
    required this.enabled,
    required this.amount,
    required this.hasAmount,
    required this.hasManualValue,
    this.orderIndex,
    this.tabIndex,
    this.itemIndex,
  });

  final String identity;
  final Map<String, dynamic> raw;
  final String name;
  final String articleNo;
  final num quantity;
  final String unitCode;
  final String sourceText;
  final bool isDerived;
  final bool enabled;
  final num amount;
  final bool hasAmount;
  final bool hasManualValue;

  /// Position of a derived accessory in the server list, recorded on the
  /// override so an excluded row can be put back where it was.
  final int? orderIndex;
  final int? tabIndex;
  final int? itemIndex;
}

Set<String> _derivedAccessorySegmentIds(List<Map<String, dynamic>> lines) {
  final ids = <String>{};
  for (final line in lines) {
    final segments = line['segments'];
    if (segments is! List) continue;
    for (final segment in segments) {
      if (segment is! Map) continue;
      final id = '${segment['segment_id'] ?? ''}'.trim();
      if (id.isNotEmpty) ids.add(id);
    }
  }
  return ids;
}

/// Pricing diagnostics are produced from the accessory *delta* BOM
/// (`buildSetDeltaBom(derivedAccessories, standardAccessoryBom)` filtered to
/// positive lines and to `quantity > 0`), so their count and order do not match
/// the displayed accessory list. Matching them positionally attached prices to
/// the wrong articles and shifted every following price as soon as one row was
/// excluded, so each row claims its own diagnostic by article identity instead.
class _AccessoryDiagnosticIndex {
  _AccessoryDiagnosticIndex(List<Map<String, dynamic>> diagnostics)
      : _pending = [...diagnostics];

  final List<Map<String, dynamic>> _pending;

  Map<String, dynamic>? take({
    String? catalogItemId,
    String? catalogVariantId,
    List<String?> codes = const [],
  }) {
    final wantedCodes = codes
        .map((code) => (code ?? '').trim())
        .where((code) => code.isNotEmpty && code != '—')
        .toSet();
    final wantedId = (catalogItemId ?? '').trim();
    final wantedVariant = (catalogVariantId ?? '').trim();

    var index = -1;
    if (wantedId.isNotEmpty) {
      index = _pending.indexWhere((entry) =>
          '${entry['catalog_item_id'] ?? ''}'.trim() == wantedId &&
          (wantedVariant.isEmpty ||
              '${entry['catalog_variant_id'] ?? ''}'.trim() == wantedVariant));
      if (index < 0) {
        index = _pending.indexWhere(
          (entry) => '${entry['catalog_item_id'] ?? ''}'.trim() == wantedId,
        );
      }
    }
    if (index < 0 && wantedCodes.isNotEmpty) {
      index = _pending.indexWhere((entry) =>
          wantedCodes.contains('${entry['article_no'] ?? ''}'.trim()) ||
          wantedCodes.contains('${entry['profile_no'] ?? ''}'.trim()));
    }
    if (index < 0) return null;
    return _pending.removeAt(index);
  }
}

List<_AccessoryDisplayLine> _accessoryDisplayLines(
  CalculatorContext contextData,
  CalculatorDraft draft,
  List<Map<String, dynamic>> derived,
  List<Map<String, dynamic>> derivedDiagnostics,
  List<Map<String, dynamic>> manualDiagnostics,
) {
  final overrideBySegment = <String, CalculatorSetContentItem>{};
  final manual = <_AccessoryDisplayLine>[];
  final manualIndex = _AccessoryDiagnosticIndex(manualDiagnostics);
  final derivedIndex = _AccessoryDiagnosticIndex(derivedDiagnostics);
  for (var tabIndex = 0; tabIndex < draft.setContents.length; tabIndex++) {
    final tab = draft.setContents[tabIndex];
    for (var itemIndex = 0; itemIndex < tab.items.length; itemIndex++) {
      final item = tab.items[itemIndex];
      if (item.isDerivedOverride && item.segmentId != null) {
        overrideBySegment[item.segmentId!] = item;
        continue;
      }
      if (!item.isManual) continue;
      if (!_isAccessorySetContentItem(contextData, item)) continue;
      final diagnostic = item.enabled
          ? manualIndex.take(
              catalogItemId: item.catalogItemId,
              catalogVariantId: item.catalogVariantId,
              codes: [item.articleNo, item.profileNo, item.baseCode],
            )
          : null;
      manual.add(_AccessoryDisplayLine(
        identity: 'manual:${tab.id}:${item.segmentId ?? '$itemIndex:${item.identity}'}',
        raw: item.raw,
        name: item.name ?? 'Manual accessory',
        articleNo: item.articleNo ?? item.profileNo ?? item.baseCode ?? '—',
        quantity: item.quantity,
        unitCode: item.salesUnitCode ?? item.unitCode ?? 'piece',
        sourceText: '${tab.label} · manual',
        isDerived: false,
        enabled: item.enabled,
        amount: _num(diagnostic?['amount']),
        hasAmount: diagnostic != null && diagnostic.containsKey('amount'),
        hasManualValue: true,
        tabIndex: tabIndex,
        itemIndex: itemIndex,
      ));
    }
  }

  final result = <_AccessoryDisplayLine>[];
  final renderedSegmentIds = <String>{};
  for (var i = 0; i < derived.length; i++) {
    final line = derived[i];
    final source = line['source'] is Map ? Map<String, dynamic>.from(line['source'] as Map) : const <String, dynamic>{};
    final segments = line['segments'] is List ? line['segments'] as List : const [];
    final segment = segments.isNotEmpty && segments.first is Map
        ? Map<String, dynamic>.from(segments.first as Map)
        : const <String, dynamic>{};
    final segmentId = '${segment['segment_id'] ?? ''}';
    final override = overrideBySegment[segmentId];
    if (segmentId.isNotEmpty) renderedSegmentIds.add(segmentId);
    final diagnostic = derivedIndex.take(
      catalogItemId: '${line['catalog_item_id'] ?? ''}',
      catalogVariantId: '${line['catalog_variant_id'] ?? ''}',
      codes: ['${line['article_no'] ?? ''}', '${line['profile_no'] ?? ''}'],
    );
    final derivedFrom = source['derived_from'] is List
        ? (source['derived_from'] as List).map((entry) => '$entry').join(', ')
        : '${source['derived_from'] ?? 'calculated BOM'}';
    result.add(_AccessoryDisplayLine(
      identity: segmentId.isNotEmpty
          ? 'derived:$segmentId'
          : 'derived:${line['catalog_item_id']}:${line['catalog_variant_id'] ?? ''}:${line['article_no'] ?? line['profile_no'] ?? ''}',
      raw: line,
      name: '${line['name'] ?? 'Accessory'}',
      articleNo: '${line['article_no'] ?? line['profile_no'] ?? '—'}',
      quantity: override?.quantity ?? _num(line['quantity']),
      unitCode: '${line['unit_code'] ?? 'piece'}',
      sourceText: 'Derived from $derivedFrom',
      isDerived: true,
      enabled: override?.enabled ?? true,
      amount: _num(diagnostic?['amount']),
      hasAmount: diagnostic != null && diagnostic.containsKey('amount'),
      hasManualValue: override != null,
      orderIndex: i,
    ));
  }

  // An excluded accessory is dropped from the server accessory list, so its row
  // has to be rebuilt from the stored override. This also covers the row right
  // after it was included again: the server list still comes from the previous
  // calculation and does not contain it yet, so without rebuilding it here the
  // row would vanish until the next Calculate.
  final restored = <MapEntry<int, _AccessoryDisplayLine>>[];
  for (final entry in overrideBySegment.entries) {
    final item = entry.value;
    if (renderedSegmentIds.contains(entry.key)) continue;
    final source = item.sourceComponent;
    final articleNo = item.articleNo ??
        item.profileNo ??
        item.baseCode ??
        '${source['article_no'] ?? source['profile_no'] ?? '—'}';
    final unitCode =
        item.salesUnitCode ?? item.unitCode ?? '${source['unit_code'] ?? 'piece'}';
    final orderIndex =
        _intFromFlexible(source['derived_order_index']) ?? result.length;
    restored.add(MapEntry(
      orderIndex,
      _AccessoryDisplayLine(
        identity: 'derived:${entry.key}',
        raw: <String, dynamic>{
          'catalog_item_id': item.catalogItemId,
          if (item.catalogVariantId != null)
            'catalog_variant_id': item.catalogVariantId,
          'name': item.name ?? source['name'],
          'article_no': articleNo,
          'unit_code': unitCode,
          'source': source,
          'segments': [
            {'segment_id': entry.key},
          ],
        },
        name: item.name ?? '${source['name'] ?? 'Accessory'}',
        articleNo: articleNo,
        quantity: item.quantity,
        unitCode: unitCode,
        sourceText: item.enabled
            ? 'Derived · included again, priced on the next calculation'
            : 'Derived · excluded from the calculation',
        isDerived: true,
        enabled: item.enabled,
        amount: 0,
        hasAmount: false,
        hasManualValue: true,
        orderIndex: orderIndex,
      ),
    ));
  }

  // Reinserting in ascending order of the recorded position restores exactly
  // the layout the list had before the rows were dropped by the server.
  restored.sort((a, b) => a.key.compareTo(b.key));
  for (final entry in restored) {
    result.insert(
      entry.key > result.length ? result.length : entry.key,
      entry.value,
    );
  }

  result.addAll(manual);
  return result;
}

class _AccessoryDisplayRow extends StatefulWidget {
  const _AccessoryDisplayRow({
    super.key,
    required this.contextData,
    required this.mediaRepository,
    required this.line,
    required this.pendingQuantity,
    required this.onQuantityChanged,
    required this.onToggle,
  });

  final CalculatorContext contextData;
  final AdminResourceRepository mediaRepository;
  final _AccessoryDisplayLine line;
  final Map<String, String> pendingQuantity;
  final ValueChanged<num> onQuantityChanged;
  final VoidCallback onToggle;

  @override
  State<_AccessoryDisplayRow> createState() => _AccessoryDisplayRowState();
}

class _AccessoryDisplayRowState extends State<_AccessoryDisplayRow> {
  /// Buffered field text. Typing only fills this, so the draft and the server
  /// are touched once on save instead of once per keystroke.
  String? get _pendingQuantity => widget.pendingQuantity[widget.line.identity];
  bool _hasFocus = false;

  void _setPendingQuantity(String value) {
    setState(() => widget.pendingQuantity[widget.line.identity] = value);
  }

  void _setFocus(bool hasFocus) {
    if (_hasFocus == hasFocus) return;
    setState(() => _hasFocus = hasFocus);
  }

  void _discardPending() {
    if (_pendingQuantity == null) return;
    setState(() => widget.pendingQuantity.remove(widget.line.identity));
  }

  void _commit() {
    final text = _pendingQuantity;
    setState(() {
      widget.pendingQuantity.remove(widget.line.identity);
      _hasFocus = false;
    });
    if (text == null) return;
    final quantity = num.tryParse(text.trim().replaceAll(',', '.'));
    // Saving the value that is already stored must not trigger a recalculation.
    if (quantity == null || quantity == widget.line.quantity) return;
    widget.onQuantityChanged(quantity);
  }

  @override
  Widget build(BuildContext context) {
    final line = widget.line;
    final colorScheme = Theme.of(context).colorScheme;
    final hasPendingEdit = _pendingQuantity != null;
    final showSaveAction = line.enabled && (hasPendingEdit || _hasFocus);
    return AnimatedOpacity(
      opacity: line.enabled ? 1 : 0.48,
      duration: const Duration(milliseconds: 140),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: Row(
          children: [
            SizedBox(
              width: 48,
              child: _CatalogNomenclatureMedia(
                item: _catalogItemForBomLine(widget.contextData, line.raw),
                repository: widget.mediaRepository,
              ),
            ),
            const SizedBox(width: 10),
            SizedBox(width: 84, child: Text(line.articleNo)),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    line.name,
                    style: line.enabled
                        ? null
                        : const TextStyle(decoration: TextDecoration.lineThrough),
                  ),
                  Text(line.sourceText, style: Theme.of(context).textTheme.bodySmall?.copyWith(color: colorScheme.onSurfaceVariant)),
                ],
              ),
            ),
            SizedBox(
              width: 90,
              child: _StableNumberField(
                key: ValueKey('accessory-qty-${line.identity}'),
                value: _pendingQuantity ?? _formatInputQuantity(line.quantity),
                enabled: line.enabled,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: const InputDecoration(isDense: true),
                onChanged: _setPendingQuantity,
                onFocusChanged: _setFocus,
              ),
            ),
            const SizedBox(width: 12),
            SizedBox(width: 70, child: Text(_formatUnitLabel(line.unitCode))),
            SizedBox(width: 100, child: Text(line.hasAmount ? _moneyFormat.format(line.amount) : '—')),
            SizedBox(
              width: 40,
              child: showSaveAction
                  ? IconButton(
                      tooltip: 'Save the entered quantity and recalculate',
                      onPressed: _commit,
                      icon: const Icon(Icons.save_outlined, size: 20),
                      color: colorScheme.primary,
                    )
                  : null,
            ),
            IconButton(
              tooltip: line.enabled ? 'Exclude accessory' : 'Include accessory',
              onPressed: () {
                _discardPending();
                widget.onToggle();
              },
              icon: Icon(line.enabled ? Icons.check_circle_outline : Icons.remove_circle_outline),
              color: _rowStateIconColor(
                context,
                enabled: line.enabled,
                hasManualValue: line.hasManualValue,
                hasPendingEdit: hasPendingEdit,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _OptionsStep extends StatefulWidget {
  const _OptionsStep({
    required this.contextData,
    required this.draft,
    required this.notifier,
    required this.optionDiagnostics,
    required this.mediaRepository,
    required this.weights,
  });

  final CalculatorContext contextData;
  final CalculatorDraft draft;
  final CalculatorDraftNotifier notifier;
  final List<Map<String, dynamic>> optionDiagnostics;
  final AdminResourceRepository mediaRepository;
  final Map<String, dynamic> weights;

  @override
  State<_OptionsStep> createState() => _OptionsStepState();
}

class _OptionsStepState extends State<_OptionsStep> {
  final _catalogItemController = TextEditingController();
  final _catalogVariantController = TextEditingController();
  final _quantityController = TextEditingController(text: '1');
  final _catalogItemFocusNode = FocusNode();
  final _catalogVariantFocusNode = FocusNode();

  String? _itemTypeCode;
  String? _catalogItemId;
  String? _catalogVariantId;
  String? _salesUnitCode;

  @override
  void dispose() {
    _catalogItemController.dispose();
    _catalogVariantController.dispose();
    _quantityController.dispose();
    _catalogItemFocusNode.dispose();
    _catalogVariantFocusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final items = _itemsForSelectedType();
    final selectedItem = _findItem(_catalogItemId);
    final variantsForItem = _allVariantsForSelectedItem();
    final selectedVariant = _findVariant(_catalogVariantId);
    final addRequiresVariant = selectedItem != null && variantsForItem.isNotEmpty;
    final canAdd = selectedItem != null && (!addRequiresVariant || selectedVariant != null);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(widget.draft.isEinzelteile ? 'Positionen' : 'Options / additional catalog positions', style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 8),
        Text(widget.draft.isEinzelteile ? 'Artikel und SKU auswählen. Länge und Originalfarbe kommen aus der SKU. Behandlungen (Beschichtung, Zuschnitt, Glaszuschnitt) sowie Länge, Breite und Schräg bei Flächenartikeln über Bearbeiten (✎).' :
          'Options are additional catalog positions selected only for the current calculation. They do not change the base set, but are added to price lines and option BOM. '
          'Additional handling (cutting, coating, glass cut) and length, width and Schräg of glass per m² are set in the position dialog (✎).',
        ),
        if (widget.weights.isNotEmpty) ...[
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerLeft,
            child: _InfoChip(
              label: 'Options / Zusätzliche Artikeln weight',
              value: _weightText(widget.weights, 'options_kg', 'options_complete'),
            ),
          ),
        ],
        const SizedBox(height: 16),
        Padding(
          padding: const EdgeInsets.only(right: 10),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              SizedBox(
                width: 220,
                child: DropdownButtonFormField<String>(
                  initialValue: _itemTypeCode,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'Item type'),
                  items: [
                    const DropdownMenuItem(value: '', child: Text('— All item types —')),
                    for (final option in widget.contextData.optionItemTypes)
                      DropdownMenuItem(value: option.code, child: Text(option.label)),
                  ],
                  onChanged: (value) => setState(() {
                    _itemTypeCode = value == null || value.isEmpty ? null : value;
                    _catalogItemId = null;
                    _catalogVariantId = null;
                    _salesUnitCode = null;
                    _catalogItemController.clear();
                    _catalogVariantController.clear();
                  }),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: _SearchableOptionField<CalculatorCatalogItemOption>(
                  label: 'Catalog item',
                  hintText: 'Type to search catalog items',
                  controller: _catalogItemController,
                  focusNode: _catalogItemFocusNode,
                  options: items,
                  displayStringForOption: _itemLabel,
                  searchStringForOption: _itemSearchText,
                  leadingBuilder: (item) => _CatalogNomenclatureMedia(
                    item: item,
                    repository: widget.mediaRepository,
                    size: 36,
                  ),
                  onSelected: (item) {
                    final variants = _variantsForItem(item.id);
                    final onlyVariant = variants.length == 1 ? variants.first : null;
                    setState(() {
                      _catalogItemId = item.id;
                      _catalogVariantId = onlyVariant?.id;
                      _salesUnitCode = _defaultSalesUnitCode(item, onlyVariant);
                      _catalogItemController.text = _itemLabel(item);
                      _catalogVariantController.text = onlyVariant == null ? '' : _variantLabel(onlyVariant);
                    });
                    if (onlyVariant == null && variants.isNotEmpty) {
                      WidgetsBinding.instance.addPostFrameCallback((_) {
                        if (!mounted) return;
                        _catalogVariantFocusNode.requestFocus();
                      });
                    }
                  },
                ),
              ),
              const SizedBox(width: 12),
              SizedBox(
                width: 150,
                child: OutlinedButton.icon(
                  onPressed: _clearOptionSelection,
                  icon: const Icon(Icons.restart_alt),
                  label: const Text('Clear'),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        if (selectedItem != null) ...[
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _CatalogOptionMediaPreview(
                item: selectedItem,
                variant: selectedVariant,
                repository: widget.mediaRepository,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _SearchableOptionField<CalculatorCatalogVariantOption>(
                      label: variantsForItem.isEmpty ? 'Catalog variant / SKU (none available)' : 'Catalog variant / SKU',
                      hintText: variantsForItem.isEmpty ? 'This catalog item has no SKU variants' : 'Type to search SKU / color / length / article no',
                      controller: _catalogVariantController,
                      focusNode: _catalogVariantFocusNode,
                      enabled: variantsForItem.isNotEmpty,
                      options: variantsForItem,
                      displayStringForOption: _variantLabel,
                      searchStringForOption: _variantSearchText,
                      leadingBuilder: (variant) => _CatalogNomenclatureMedia(
                        item: selectedItem,
                        variant: variant,
                        repository: widget.mediaRepository,
                        size: 36,
                      ),
                      onSelected: (variant) => setState(() {
                        _catalogVariantId = variant.id;
                        _salesUnitCode = _defaultSalesUnitCode(selectedItem, variant);
                        _catalogVariantController.text = _variantLabel(variant);
                      }),
                    ),
                    const SizedBox(height: 6),
                    Align(
                      alignment: Alignment.centerRight,
                      child: Text(
                        _skuCountLabel(variantsForItem),
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ),
                    const SizedBox(height: 12),
                    _optionAddPanel(
                      canAdd: canAdd,
                      addRequiresVariant: addRequiresVariant,
                      selectedItem: selectedItem,
                      selectedVariant: selectedVariant,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ],
        const SizedBox(height: 20),
        _SelectedOptionsTable(
          isEinzelteile: widget.draft.isEinzelteile,
          contextData: widget.contextData,
          mediaRepository: widget.mediaRepository,
          options: widget.draft.options,
          optionDiagnostics: widget.optionDiagnostics,
          onQuantityChanged: widget.notifier.updateOptionQuantity,
          onEdit: (index) => _editOption(index, widget.draft.options[index]),
          onRemove: widget.notifier.removeOptionAt,
        ),
      ],
    );
  }

  List<CalculatorCatalogItemOption> _itemsForSelectedType() {
    final template = widget.contextData.templates.where((entry) => entry.id == widget.draft.templateId).firstOrNull;
    final etItems = (template?.uiSchema['option_catalog_item_ids'] as List? ?? const []).map((value) => '$value').toSet();
    return widget.contextData.optionCatalogItems.where((item) {
      if (widget.draft.isEinzelteile && etItems.isNotEmpty && !etItems.contains(item.id)) return false;
      if (!item.isSelectable) return false;
      if (_itemTypeCode != null && item.itemTypeCode != _itemTypeCode) return false;
      return true;
    }).toList(growable: false);
  }

  List<CalculatorCatalogVariantOption> _allVariantsForSelectedItem() {
    final itemId = _catalogItemId;
    if (itemId == null) return const [];
    return _variantsForItem(itemId);
  }

  List<CalculatorCatalogVariantOption> _variantsForItem(String itemId) {
    return widget.contextData.optionCatalogVariants
        .where((entry) => entry.catalogItemId == itemId && entry.isSelectable)
        .toList(growable: false);
  }

  CalculatorCatalogItemOption? _findItem(String? id) {
    if (id == null) return null;
    final item = widget.contextData.optionCatalogItems
        .where((entry) => entry.id == id)
        .cast<CalculatorCatalogItemOption?>()
        .firstOrNull;
    return item ?? (widget.contextData.customPaintCatalogItem?.id == id ? widget.contextData.customPaintCatalogItem : null);
  }

  CalculatorCatalogVariantOption? _findVariant(String? id) {
    if (id == null) return null;
    return widget.contextData.optionCatalogVariants.where((entry) => entry.id == id).cast<CalculatorCatalogVariantOption?>().firstOrNull;
  }

  String _itemLabel(CalculatorCatalogItemOption item) {
    return [
      if (item.baseCode.isNotEmpty) item.baseCode,
      if (item.profileNo != null && item.profileNo!.isNotEmpty) item.profileNo,
      item.name,
    ].whereType<String>().where((entry) => entry.isNotEmpty).join(' · ');
  }

  String _itemSearchText(CalculatorCatalogItemOption item) {
    final variantText = widget.contextData.optionCatalogVariants
        .where((variant) => variant.catalogItemId == item.id && variant.isSelectable)
        .map(_variantLabel)
        .join(' ');
    return '${_itemLabel(item)} ${item.shortName ?? ''} ${item.itemTypeCode} $variantText';
  }

  String _variantLabel(CalculatorCatalogVariantOption variant) {
    final primaryCode = _variantPrimaryCode(variant) ?? variant.id;
    final color = _firstNonEmpty([variant.colorName, variant.colorCode]);
    final length = _formatLengthMm(variant.lengthMm);

    return _joinDistinctTextParts([
      primaryCode,
      if (!_containsNormalized(primaryCode, color)) color,
      if (!_containsNormalized(primaryCode, length)) length,
    ]);
  }

  String _variantSearchText(CalculatorCatalogVariantOption variant) {
    return _joinDistinctTextParts([
      _variantLabel(variant),
      variant.profileNo,
      variant.variantSku,
      variant.articleNo,
      variant.colorName,
      variant.colorCode,
      _formatLengthMm(variant.lengthMm),
      variant.glassTypeCode,
      variant.coatingTypeCode,
      variant.systemCode,
      variant.systemName,
    ]);
  }

  String? _variantPrimaryCode(CalculatorCatalogVariantOption variant) {
    return _firstNonEmpty([variant.variantSku, variant.articleNo]);
  }

  String? _firstNonEmpty(Iterable<String?> values) {
    for (final raw in values) {
      final value = raw?.trim();
      if (value != null && value.isNotEmpty) return value;
    }
    return null;
  }

  bool _containsNormalized(String? haystack, String? needle) {
    final normalizedHaystack = _normalize(haystack ?? '');
    final normalizedNeedle = _normalize(needle ?? '');
    if (normalizedHaystack.isEmpty || normalizedNeedle.isEmpty) return false;
    return normalizedHaystack.contains(normalizedNeedle);
  }

  String _skuCountLabel(List<CalculatorCatalogVariantOption> variants) {
    final count = variants.length;
    if (count == 0) return '0 SKUs found';
    if (count == 1) return '1 SKU found';
    return '$count SKUs found';
  }

  Widget _optionAddPanel({
    required bool canAdd,
    required bool addRequiresVariant,
    required CalculatorCatalogItemOption? selectedItem,
    required CalculatorCatalogVariantOption? selectedVariant,
  }) {
    // Glass per m² is ordered in pieces (width × length follow in the position dialog).
    final isArea = selectedItem?.measureTypeCode == 'sqm';
    final salesUnitOptions = isArea ? const ['piece'] : _salesUnitOptions(selectedItem, selectedVariant);
    final salesUnitCode = isArea ? 'piece' : _effectiveSalesUnitCode(selectedItem, selectedVariant);
    final packageInfoLabel = _packageInfoLabel(selectedItem, selectedVariant);

    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Theme.of(context).dividerColor),
        color: Theme.of(context).colorScheme.surface,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _optionQuantityAndAddRow(
            canAdd: canAdd,
            addRequiresVariant: addRequiresVariant,
            selectedVariant: selectedVariant,
            salesUnitOptions: salesUnitOptions,
            salesUnitCode: salesUnitCode,
            packageInfoLabel: packageInfoLabel,
          ),
        ],
      ),
    );
  }

  Widget _optionQuantityAndAddRow({
    required bool canAdd,
    required bool addRequiresVariant,
    required CalculatorCatalogVariantOption? selectedVariant,
    required List<String> salesUnitOptions,
    required String salesUnitCode,
    required String? packageInfoLabel,
  }) {
    final normalizedSalesUnit = salesUnitOptions.contains(salesUnitCode)
        ? salesUnitCode
        : (salesUnitOptions.isEmpty ? 'piece' : salesUnitOptions.first);

    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        SizedBox(
          width: 88,
          child: TextField(
            controller: _quantityController,
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(
              labelText: 'Qty',
              isDense: true,
            ),
          ),
        ),
        const SizedBox(width: 12),
        SizedBox(
          width: 132,
          child: DropdownButtonFormField<String>(
            key: ValueKey('sales-unit-$normalizedSalesUnit-${salesUnitOptions.join('|')}'),
            initialValue: normalizedSalesUnit,
            isExpanded: true,
            decoration: const InputDecoration(
              labelText: 'Unit',
              isDense: true,
            ),
            items: [
              for (final unit in salesUnitOptions)
                DropdownMenuItem(
                  value: unit,
                  child: Text(_formatUnitLabel(unit), overflow: TextOverflow.ellipsis),
                ),
            ],
            onChanged: salesUnitOptions.length > 1 ? (value) => setState(() => _salesUnitCode = value) : null,
          ),
        ),
        if (packageInfoLabel != null) ...[
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              packageInfoLabel,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
            ),
          ),
        ],
        const SizedBox(width: 12),
        if (addRequiresVariant && selectedVariant == null)
          Expanded(
            child: Text(
              'Select concrete SKU before adding.',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          )
        else
          const Spacer(),
        FilledButton.icon(
          onPressed: canAdd ? _addSelectedOption : null,
          style: FilledButton.styleFrom(
            minimumSize: const Size(150, 42),
            padding: const EdgeInsets.symmetric(horizontal: 22),
            textStyle: Theme.of(context).textTheme.titleSmall,
          ),
          icon: const Icon(Icons.add),
          label: const Text('Add option'),
        ),
      ],
    );
  }

  List<String> _salesUnitOptions(
    CalculatorCatalogItemOption? item,
    CalculatorCatalogVariantOption? variant,
  ) {
    final roundingCode = _normalizeText(variant?.saleRoundingCode) ?? _normalizeText(item?.saleRoundingCode);
    final packageUnit = _normalizeUnitCode(variant?.packageUnitCode) ?? _normalizeUnitCode(item?.packageUnitCode);
    final explicit = variant != null && variant.allowedSalesUnitCodes.isNotEmpty
        ? variant.allowedSalesUnitCodes
        : item?.allowedSalesUnitCodes ?? const <String>[];

    final candidates = <String?>[
      if (roundingCode == 'package_only' && packageUnit != null)
        packageUnit
      else if (explicit.isNotEmpty)
        ...explicit
      else ...[
        variant?.defaultSalesUnitCode,
        item?.defaultSalesUnitCode,
        item?.measureTypeCode,
        packageUnit,
        variant?.packageContentUnitCode,
        item?.packageContentUnitCode,
      ],
    ];

    final result = <String>[];
    for (final raw in candidates) {
      final unit = _normalizeUnitCode(raw);
      if (unit == null || result.contains(unit)) continue;
      result.add(unit);
      if (roundingCode == 'package_only') break;
    }
    return result.isEmpty ? const ['piece'] : result;
  }

  String _effectiveSalesUnitCode(
    CalculatorCatalogItemOption? item,
    CalculatorCatalogVariantOption? variant,
  ) {
    final options = _salesUnitOptions(item, variant);
    final selected = _normalizeUnitCode(_salesUnitCode);
    if (selected != null && options.contains(selected)) return selected;
    return _defaultSalesUnitCode(item, variant);
  }

  String _defaultSalesUnitCode(
    CalculatorCatalogItemOption? item,
    CalculatorCatalogVariantOption? variant,
  ) {
    final options = _salesUnitOptions(item, variant);
    final candidates = <String?>[
      variant?.defaultSalesUnitCode,
      item?.defaultSalesUnitCode,
      item?.measureTypeCode,
      variant?.packageUnitCode,
      item?.packageUnitCode,
      variant?.packageContentUnitCode,
      item?.packageContentUnitCode,
    ];
    for (final raw in candidates) {
      final unit = _normalizeUnitCode(raw);
      if (unit != null && options.contains(unit)) return unit;
    }
    return options.first;
  }

  String? _packageInfoLabel(
    CalculatorCatalogItemOption? item,
    CalculatorCatalogVariantOption? variant,
  ) {
    final packageUnit = _normalizeUnitCode(variant?.packageUnitCode) ?? _normalizeUnitCode(item?.packageUnitCode);
    final contentUnit = _normalizeUnitCode(variant?.packageContentUnitCode) ?? _normalizeUnitCode(item?.packageContentUnitCode);
    final contentQty = variant?.packageContentQty ?? item?.packageContentQty;
    final roundingCode = _normalizeText(variant?.saleRoundingCode) ?? _normalizeText(item?.saleRoundingCode);
    if (packageUnit == null || contentUnit == null || contentQty == null || contentQty <= 0) return null;
    final roundingLabel = switch (roundingCode) {
      'exact' => 'exact',
      'ceil_package' => 'round to package',
      'package_only' => 'package only',
      _ => null,
    };
    final base = '1 ${_formatUnitLabel(packageUnit)} = ${_formatInputQuantity(contentQty)} ${_formatUnitLabel(contentUnit)}';
    return roundingLabel == null ? base : '$base · $roundingLabel';
  }

  String? _normalizeText(String? value) {
    final text = value?.trim().toLowerCase();
    return text == null || text.isEmpty ? null : text;
  }

  String? _normalizeUnitCode(String? value) {
    final text = _normalizeText(value)?.replaceAll(RegExp(r'\s+'), '_');
    if (text == null) return null;
    switch (text) {
      case 'm':
      case 'meter':
      case 'meters':
      case 'metre':
      case 'metres':
        return 'meter';
      case 'karton':
      case 'carton':
      case 'box':
      case 'package':
        return 'carton';
      case 'rolle':
      case 'roll':
        return 'roll';
      case 'stk':
      case 'stk.':
      case 'st':
      case 'pc':
      case 'pcs':
      case 'piece':
      case 'pieces':
        return 'piece';
      case 'm2':
      case 'sqm':
      case 'square_meter':
      case 'square_meters':
        return 'sqm';
      case 'prozent':
      case 'percent':
      case '%':
        return 'percent';
      default:
        return text;
    }
  }

  void _clearOptionSelection() {
    setState(() {
      _itemTypeCode = null;
      _catalogItemId = null;
      _catalogVariantId = null;
      _salesUnitCode = null;
      _catalogItemController.clear();
      _catalogVariantController.clear();
      _quantityController.text = '1';
    });
  }

  /// Glass cuts (GZO, SRGH) are charged with "Handling 30 min" (art. 30). It is added once with quantity 1;
  /// the real quantity is set after the work, see the Attention message.
  void _addGlassCutHandlingPosition(String? parentItemId, List<CalculatorSelectedAdditionalHandling> handlings) {
    final definitions = widget.contextData.additionalHandlingByParentItemId[parentItemId] ?? const <CalculatorAdditionalHandlingOption>[];
    final hasGlassCut = handlings.any((handling) => definitions.any((definition) =>
        _isGlassCutHandling(definition) && definition.catalogItemId == handling.catalogItemId));
    final handlingItem = widget.contextData.optionCatalogItems
        .where((item) => item.baseCode.trim() == _glassCutHandlingArticleNo)
        .firstOrNull;
    if (!hasGlassCut || handlingItem == null
        || widget.draft.options.any((option) => option.catalogItemId == handlingItem.id)) {
      return;
    }
    widget.notifier.addCatalogOption(
      catalogItemId: handlingItem.id,
      catalogVariantId: _variantsForItem(handlingItem.id).firstOrNull?.id,
      quantity: 1,
      salesUnitCode: _defaultSalesUnitCode(handlingItem, _variantsForItem(handlingItem.id).firstOrNull),
    );
  }

  /// Position dialog (✎): length and width of glass per m² and all additional handlings (Schräg from SRGH).
  Future<void> _editOption(int index, CalculatorSelectedOption option) async {
    final edited = await showDialog<CalculatorSelectedOption>(
      context: context,
      builder: (_) => _OptionEditDialog(option: option, item: _findItem(option.catalogItemId),
          variant: _findVariant(option.catalogVariantId), contextData: widget.contextData),
    );
    if (edited == null || !mounted) return;
    widget.notifier.updateOption(index, edited);
    _addGlassCutHandlingPosition(edited.catalogItemId, edited.additionalHandlings
        .where((handling) => !option.additionalHandlings.any((entry) => entry.catalogItemId == handling.catalogItemId))
        .toList());
  }

  void _addSelectedOption() {
    final itemId = _catalogItemId;
    if (itemId == null) return;
    final quantity = num.tryParse(_quantityController.text.replaceAll(',', '.')) ?? 1;
    final item = _findItem(itemId);
    final variant = _findVariant(_catalogVariantId);
    // Glass per m² is ordered in pieces; its width and length are entered in the position dialog.
    final isArea = item?.measureTypeCode == 'sqm';
    final option = CalculatorSelectedOption(
      catalogItemId: itemId,
      catalogVariantId: _catalogVariantId,
      quantity: quantity <= 0 ? 1 : quantity,
      salesUnitCode: isArea ? 'piece' : _effectiveSalesUnitCode(item, variant),
    );
    final index = widget.draft.options.length;
    widget.notifier.addCatalogOption(
      catalogItemId: itemId,
      catalogVariantId: option.catalogVariantId,
      quantity: option.quantity,
      salesUnitCode: option.salesUnitCode,
    );
    setState(() {
      _catalogVariantId = null;
      _salesUnitCode = _defaultSalesUnitCode(_findItem(itemId), null);
      _catalogVariantController.clear();
      _quantityController.text = '1';
    });
    if (isArea) _editOption(index, option);
  }
}

const _glassCutHandlingArticleNo = '30';

/// Handlings entered once per option with their own fields (ZLK colour, PZSO cuts, GZO / SRGH glass cuts).
bool _isParameterizedHandling(CalculatorAdditionalHandlingOption definition) =>
    definition.isCoating || definition.isCutting || _isGlassCutHandling(definition);

/// Glass cuts: GZO rectangular pieces, SRGH slanted cut. Both add "Handling 30 min".
bool _isGlassCutHandling(CalculatorAdditionalHandlingOption definition) =>
    definition.isGlassCutting || definition.isGlassSchraegCutting;

/// Schräg of a glass position follows its SRGH cut: L2 → 1 Schräg, L2 and L3 → 2 Schräg, no SRGH → Standard.
int _schraegCountFromHandlings(
  List<CalculatorSelectedAdditionalHandling> handlings,
  List<CalculatorAdditionalHandlingOption> definitions,
) {
  final schraegCut = handlings.where((handling) => definitions.any((definition) =>
      definition.isGlassSchraegCutting && definition.catalogItemId == handling.catalogItemId)).firstOrNull;
  if (schraegCut == null) return 0;
  return (schraegCut.glassL3Mm ?? 0) >= 1 ? 2 : 1;
}

String? _optionHandlingError(
  List<CalculatorSelectedAdditionalHandling> handlings,
  List<CalculatorAdditionalHandlingOption> definitions,
  String? unit,
  int? stockLength,
  num quantity,
) {
  for (final handling in handlings) {
    final definition = definitions.where((entry) => entry.catalogItemId == handling.catalogItemId).firstOrNull;
    if (definition == null) return 'This handling is no longer available for the option.';
    if (handling.quantity <= 0 || (definition.maxQuantity > 0 && handling.quantity > definition.maxQuantity)) {
      return '${definition.displayName}: enter a quantity from 1 to ${definition.maxQuantity}.';
    }
    if (definition.isCoating && handling.colorCode?.trim().isNotEmpty != true) {
      return 'ZLK: select the desired color.';
    }
    if (definition.isGlassSchraegCutting && (handling.glassL2Mm ?? 0) < 1) {
      return 'SRGH: L2 (mm) eingeben; L3 nur bei 2 Schräg.';
    }
    if (definition.isGlassCutting && (handling.cuts.isEmpty || handling.cuts.any((cut) =>
        cut.quantity < 1 || cut.lengthMm < 1 || (cut.widthMm ?? 0) < 1))) {
      return 'GZO: Anzahl, Länge und Breite (mm) der Zuschnitte eingeben.';
    }
    if (definition.isCutting) {
      if (_formatUnitLabel(unit) != 'Stk' || stockLength == null || stockLength <= 1 || quantity % 1 != 0 || quantity < 1 || quantity > 200) {
        return 'PZSO: select a stock SKU and 1–200 whole bars (Stk).';
      }
      if (handling.cuts.isEmpty || handling.cuts.length > 50 || handling.cuts.any((cut) =>
          cut.quantity < 1 || cut.lengthMm < 1 || cut.lengthMm > stockLength)) {
        return 'PZSO: enter cut quantities and lengths within the stock length.';
      }
      if (handling.cuts.fold<int>(0, (sum, cut) => sum + cut.quantity) > 200) {
        return 'PZSO: maximum 200 cut pieces per option.';
      }
      if (!_optionCutsFitStockBars(stockLength, quantity.toInt(), handling.cuts)) {
        return 'PZSO: cuts do not fit into ${quantity.toInt()} × $stockLength mm (kerf 3 mm).';
      }
    }
  }
  return null;
}

bool _optionCutsFitStockBars(
  int stockLengthMm,
  int stockQuantity,
  List<CalculatorOptionCut> cuts,
) {
  const kerfMm = 3;
  final pieces = <int>[
    for (final cut in cuts)
      for (var index = 0; index < cut.quantity; index++) cut.lengthMm,
  ]..sort((a, b) => b.compareTo(a));
  final capacity = stockLengthMm + kerfMm;
  if (pieces.fold<int>(0, (sum, length) => sum + length + kerfMm) > stockQuantity * capacity) {
    return false;
  }

  final remaining = List<int>.filled(stockQuantity, capacity);
  final memo = <String>{};
  var attempts = 0;
  late bool Function(int index) pack;
  pack = (index) {
    if (index == pieces.length) return true;
    if (++attempts > 100000) return false;
    final sortedRemaining = [...remaining]..sort((a, b) => b.compareTo(a));
    final key = '$index|${sortedRemaining.join(',')}';
    if (memo.contains(key)) return false;

    final required = pieces[index] + kerfMm;
    final tried = <int>{};
    for (var bar = 0; bar < remaining.length; bar++) {
      final available = remaining[bar];
      if (available < required || !tried.add(available)) continue;
      remaining[bar] -= required;
      if (pack(index + 1)) return true;
      remaining[bar] = available;
    }
    memo.add(key);
    return false;
  };
  return pack(0);
}

class _OptionHandlingRow extends StatelessWidget {
  const _OptionHandlingRow({required this.label, required this.child});

  final String label;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 210,
          child: Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Text(
              label,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(child: child),
      ],
    );
  }
}

class _OptionHandlingFields extends StatelessWidget {
  const _OptionHandlingFields({super.key, required this.definition, required this.value, required this.contextData, required this.onChanged});

  final CalculatorAdditionalHandlingOption definition;
  final CalculatorSelectedAdditionalHandling value;
  final CalculatorContext contextData;
  final ValueChanged<CalculatorSelectedAdditionalHandling> onChanged;

  @override
  Widget build(BuildContext context) {
    if (definition.isCoating) {
      final colors = <String, CalculatorOption>{};
      for (final entry in [...(contextData.references['colors'] ?? const <CalculatorOption>[]),
        ...(contextData.references['ral_colors'] ?? const <CalculatorOption>[])]) {
        colors[entry.code] = entry;
      }
      return Row(
        children: [
          Expanded(
            child: Autocomplete<CalculatorOption>(
              initialValue: TextEditingValue(text: value.colorCode ?? ''),
              displayStringForOption: (entry) => entry.code,
              optionsBuilder: (text) {
                final search = text.text.trim().toLowerCase();
                return colors.values.where((entry) => '${entry.code} ${entry.label}'.toLowerCase().contains(search)).take(20);
              },
              onSelected: (entry) => onChanged(value.copyWith(colorCode: entry.code)),
              fieldViewBuilder: (context, controller, focus, onSubmitted) => TextFormField(
                controller: controller,
                focusNode: focus,
                maxLength: 100,
                decoration: const InputDecoration(
                  isDense: true,
                  labelText: 'Desired color / RAL',
                  counterText: '',
                ),
                onChanged: (text) => onChanged(value.copyWith(colorCode: text)),
                onFieldSubmitted: (_) => onSubmitted(),
              ),
            ),
          ),
          const SizedBox(width: 80),
        ],
      );
    }
    if (definition.isGlassSchraegCutting) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: _StableNumberField(
                  key: ValueKey('${value.catalogItemId}-glass-l2'),
                  value: '${value.glassL2Mm ?? ''}',
                  enabled: true,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(labelText: 'L2, mm', isDense: true),
                  onChanged: (text) => onChanged(value.copyWith(glassL2Mm: int.tryParse(text) ?? 0)),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _StableNumberField(
                  key: ValueKey('${value.catalogItemId}-glass-l3'),
                  value: '${value.glassL3Mm ?? ''}',
                  enabled: true,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(labelText: 'L3, mm (2 Schräg)', isDense: true),
                  onChanged: (text) => onChanged(value.copyWith(glassL3Mm: int.tryParse(text) ?? 0)),
                ),
              ),
              const SizedBox(width: 80),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            'L1 = Länge, B1 = Breite der Position. L2 → 1 Schräg, L2 und L3 → 2 Schräg. "Handling 30 min" wird als Position ergänzt.',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
      );
    }
    if (!definition.isCutting && !definition.isGlassCutting) return const SizedBox.shrink();
    final isGlass = definition.isGlassCutting;

    // GZO glass pieces carry a width; PZSO cuts have none.
    final emptyCut = CalculatorOptionCut(lengthMm: 0, quantity: 1, widthMm: isGlass ? 0 : null);
    final cuts = value.cuts.isEmpty ? [emptyCut] : value.cuts;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var index = 0; index < cuts.length; index++)
          Padding(
            padding: EdgeInsets.only(top: index == 0 ? 0 : 6),
            child: Row(
              children: [
                SizedBox(
                  width: 80,
                  child: _StableNumberField(
                    key: ValueKey('${value.catalogItemId}-cut-qty-$index'),
                    value: '${cuts[index].quantity}',
                    enabled: true,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(labelText: 'Qty', isDense: true),
                    onChanged: (text) {
                      final nextCuts = value.cuts.isEmpty ? [...cuts] : [...value.cuts];
                      nextCuts[index] = CalculatorOptionCut(
                        lengthMm: nextCuts[index].lengthMm,
                        quantity: int.tryParse(text) ?? 0,
                        widthMm: nextCuts[index].widthMm,
                      );
                      onChanged(value.copyWith(cuts: nextCuts));
                    },
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _StableNumberField(
                    key: ValueKey('${value.catalogItemId}-cut-length-$index'),
                    value: '${cuts[index].lengthMm}',
                    enabled: true,
                    keyboardType: TextInputType.number,
                    decoration: InputDecoration(labelText: isGlass ? 'Länge, mm' : 'Length, mm', isDense: true),
                    onChanged: (text) {
                      final nextCuts = value.cuts.isEmpty ? [...cuts] : [...value.cuts];
                      nextCuts[index] = CalculatorOptionCut(
                        lengthMm: int.tryParse(text) ?? 0,
                        quantity: nextCuts[index].quantity,
                        widthMm: nextCuts[index].widthMm,
                      );
                      onChanged(value.copyWith(cuts: nextCuts));
                    },
                  ),
                ),
                if (isGlass) ...[
                  const SizedBox(width: 8),
                  Expanded(
                    child: _StableNumberField(
                      key: ValueKey('${value.catalogItemId}-cut-width-$index'),
                      value: '${cuts[index].widthMm ?? 0}',
                      enabled: true,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(labelText: 'Breite, mm', isDense: true),
                      onChanged: (text) {
                        final nextCuts = value.cuts.isEmpty ? [...cuts] : [...value.cuts];
                        nextCuts[index] = CalculatorOptionCut(
                          lengthMm: nextCuts[index].lengthMm,
                          quantity: nextCuts[index].quantity,
                          widthMm: int.tryParse(text) ?? 0,
                        );
                        onChanged(value.copyWith(cuts: nextCuts));
                      },
                    ),
                  ),
                ],
                if (index == 0)
                  IconButton(
                    tooltip: 'Add cut',
                    visualDensity: VisualDensity.compact,
                    onPressed: value.cuts.length < 50
                        ? () => onChanged(value.copyWith(
                              cuts: [
                                ...value.cuts,
                                if (value.cuts.isEmpty) cuts.first,
                                emptyCut,
                              ],
                            ))
                        : null,
                    icon: const Icon(Icons.add, size: 18),
                  )
                else
                  const SizedBox(width: 40),
                IconButton(
                  tooltip: 'Remove cut',
                  visualDensity: VisualDensity.compact,
                  onPressed: value.cuts.isEmpty
                      ? null
                      : () => onChanged(value.copyWith(cuts: [...value.cuts]..removeAt(index))),
                  icon: const Icon(Icons.close, size: 18),
                ),
              ],
            ),
          ),
        const SizedBox(height: 4),
        Text(
          isGlass
              ? 'Zuschnitt in Stücke (Anzahl × Länge × Breite); das Glas bleibt voll berechnet. "Handling 30 min" wird als Position ergänzt.'
              : 'Stock bars remain charged in full. REST is calculated with a 3 mm saw kerf.',
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ],
    );
  }
}

class _OptionEditDialog extends StatefulWidget {
  const _OptionEditDialog({required this.option, required this.item, required this.variant, required this.contextData});
  final CalculatorSelectedOption option;
  final CalculatorCatalogItemOption? item;
  final CalculatorCatalogVariantOption? variant;
  final CalculatorContext contextData;

  @override
  State<_OptionEditDialog> createState() => _OptionEditDialogState();
}

class _OptionEditDialogState extends State<_OptionEditDialog> {
  late CalculatorSelectedOption _option;
  String? _error;

  @override
  void initState() {
    super.initState();
    _option = widget.option;
  }

  @override
  Widget build(BuildContext context) {
    // Glass per m² is ordered in pieces of width × length (area, minimum and Schräg are calculated).
    final isArea = widget.item?.measureTypeCode == 'sqm';
    // The slanted cut (SRGH) needs the width × length of the position: not offered for glass sold per piece (plates).
    final definitions = (widget.contextData.additionalHandlingByParentItemId[widget.item?.id] ?? const <CalculatorAdditionalHandlingOption>[])
        .where((definition) => isArea || !definition.isGlassSchraegCutting)
        .toList();
    final schraegCount = _schraegCountFromHandlings(_option.additionalHandlings, definitions);
    final units = widget.variant?.allowedSalesUnitCodes.isNotEmpty == true
      ? widget.variant!.allowedSalesUnitCodes
      : widget.item?.allowedSalesUnitCodes ?? const <String>[];
    final selectedUnit = isArea ? 'piece'
        : _option.salesUnitCode ?? widget.variant?.defaultSalesUnitCode ?? widget.item?.defaultSalesUnitCode ?? 'piece';
    final availableUnits = {...units, selectedUnit};
    return AlertDialog(
      title: const Text('Option · unit / handling'),
      content: SizedBox(width: 540, child: SingleChildScrollView(child: Column(
        mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(widget.variant?.displayName ?? widget.item?.displayName ?? 'Option'),
          const SizedBox(height: 12),
          if (isArea) ...[
            Row(children: [
              Expanded(child: _StableNumberField(value: '${_option.lengthMm ?? ''}', enabled: true,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(labelText: 'Länge, mm', isDense: true),
                onChanged: (text) => setState(() => _option = _option.copyWith(
                  lengthMm: int.tryParse(text), clearLength: text.isEmpty)))),
              const SizedBox(width: 8),
              Expanded(child: _StableNumberField(value: '${_option.widthMm ?? ''}', enabled: true,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(labelText: 'Breite, mm', isDense: true),
                onChanged: (text) => setState(() => _option = _option.copyWith(
                  widthMm: int.tryParse(text), clearWidth: text.isEmpty)))),
              const SizedBox(width: 8),
              Expanded(child: InputDecorator(
                decoration: const InputDecoration(labelText: 'Schräg', isDense: true),
                child: Text(schraegCount == 0 ? 'Standard (GZO)' : '$schraegCount Schräg (SRGH)'))),
            ]),
            const SizedBox(height: 4),
            Text('Menge = Stückzahl; Fläche und Mindestmenge berechnet der Rechner. Schräg ergibt sich aus dem Schrägschnitt (SRGH).',
              style: Theme.of(context).textTheme.bodySmall),
          ] else
            DropdownButtonFormField<String>(key: ValueKey(selectedUnit), initialValue: selectedUnit,
              decoration: const InputDecoration(labelText: 'Unit', isDense: true),
              items: [for (final unit in availableUnits) DropdownMenuItem(value: unit, child: Text(_formatUnitLabel(unit)))],
              onChanged: (unit) => setState(() => _option = _option.copyWith(salesUnitCode: unit))),
          for (final definition in definitions)
            Builder(
              builder: (context) {
                final handling = _option.additionalHandlings
                    .where((entry) => entry.catalogItemId == definition.catalogItemId)
                    .firstOrNull;
                return Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SizedBox(
                        width: 38,
                        child: Checkbox(
                          value: handling != null,
                          visualDensity: VisualDensity.compact,
                          onChanged: (enabled) => setState(() {
                            final selected = _option.additionalHandlings
                                .where((entry) => entry.catalogItemId != definition.catalogItemId)
                                .toList();
                            if (enabled == true) {
                              selected.add(CalculatorSelectedAdditionalHandling(
                                catalogItemId: definition.catalogItemId,
                                quantity: 1,
                                cuts: definition.isCutting || definition.isGlassCutting
                                    ? [CalculatorOptionCut(lengthMm: 0, quantity: 1, widthMm: definition.isGlassCutting ? 0 : null)]
                                    : const [],
                              ));
                            }
                            _option = _option.copyWith(
                              additionalHandlings: selected,
                              salesUnitCode: enabled == true && definition.isCutting && units.contains('piece')
                                  ? 'piece'
                                  : null,
                            );
                          }),
                        ),
                      ),
                      Expanded(
                        child: _OptionHandlingRow(
                          label: definition.displayName,
                          child: handling == null
                              ? const SizedBox(height: 40)
                              : _isParameterizedHandling(definition)
                                  ? _OptionHandlingFields(
                                      key: ValueKey(definition.catalogItemId),
                                      definition: definition,
                                      value: handling,
                                      contextData: widget.contextData,
                                      onChanged: _updateHandling,
                                    )
                                  : Row(
                                      children: [
                                        Expanded(
                                          child: _StableNumberField(
                                            value: _formatInputQuantity(handling.quantity),
                                            enabled: true,
                                            keyboardType: TextInputType.number,
                                            decoration: InputDecoration(
                                              labelText: 'Qty',
                                              helperText: 'max ${_formatInputQuantity(definition.maxQuantity)}',
                                              isDense: true,
                                            ),
                                            onChanged: (text) => _updateHandling(
                                              handling.copyWith(quantity: num.tryParse(text.replaceAll(',', '.')) ?? 1),
                                            ),
                                          ),
                                        ),
                                        const SizedBox(width: 80),
                                      ],
                                    ),
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
          if (_error != null) Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
        ],
      ))),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
        FilledButton(onPressed: () {
          final error = isArea && ((_option.lengthMm ?? 0) < 1 || (_option.widthMm ?? 0) < 1 || _option.quantity % 1 != 0)
              ? 'Länge und Breite (mm) sowie ganze Stückzahl eingeben.'
              : _optionHandlingError(_option.additionalHandlings, definitions,
                  selectedUnit, widget.variant?.lengthMm, _option.quantity);
          if (error != null) {
            if (error.startsWith('PZSO: cuts do not fit into ')) {
              showTopNotification(
                context,
                error,
                type: TopNotificationType.error,
              );
              setState(() => _error = null);
            } else {
              setState(() => _error = error);
            }
            return;
          }
          Navigator.of(context).pop(_option.copyWith(salesUnitCode: selectedUnit,
              schraegCount: isArea ? schraegCount : null, additionalHandlings: [
            for (final handling in _option.additionalHandlings)
              definitions.any((definition) => definition.catalogItemId == handling.catalogItemId && _isParameterizedHandling(definition))
                  ? handling.copyWith(quantity: 1) : handling,
          ]));
        }, child: const Text('Save')),
      ],
    );
  }

  void _updateHandling(CalculatorSelectedAdditionalHandling handling) {
    setState(() => _option = _option.copyWith(additionalHandlings: [
      for (final entry in _option.additionalHandlings)
        entry.catalogItemId == handling.catalogItemId ? handling : entry,
    ]));
  }
}

class _SectionPreviewPlaceholder extends StatelessWidget {
  const _SectionPreviewPlaceholder({this.size = 104});

  final double size;

  @override
  Widget build(BuildContext context) {
    final compact = size < 64;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Theme.of(context).dividerColor),
      ),
      child: compact
          ? const Icon(Icons.image_not_supported_outlined, size: 18)
          : const Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(Icons.image_not_supported_outlined),
                SizedBox(height: 6),
                Text('no media\npreview', textAlign: TextAlign.center),
              ],
            ),
    );
  }
}

class _CatalogOptionMediaPreview extends StatelessWidget {
  const _CatalogOptionMediaPreview({
    required this.item,
    required this.variant,
    required this.repository,
    this.size = 104,
  });

  final CalculatorCatalogItemOption item;
  final CalculatorCatalogVariantOption? variant;
  final AdminResourceRepository repository;
  final double size;

  @override
  Widget build(BuildContext context) {
    final mediaRef = _mediaFileRef;
    if (mediaRef == null) {
      return _SectionPreviewPlaceholder(size: size);
    }

    return _CatalogOptionMediaFrame(
      mediaRef: mediaRef,
      detailMediaRef: _detailMediaFileRef ?? mediaRef,
      repository: repository,
      size: size,
      showPreviewAction: size >= 64,
    );
  }

  MediaFileRef? get _mediaFileRef {
    final variantFileId = variant?.imageFileId?.trim();
    final itemFileId = item.mediaFileId?.trim();
    final fileId = variantFileId != null && variantFileId.isNotEmpty
        ? variantFileId
        : itemFileId != null && itemFileId.isNotEmpty
            ? itemFileId
            : null;
    if (fileId == null) return null;

    final variantDisplayName = variant?.displayName;
    final variantName = variantDisplayName?.trim();
    final itemName = item.displayName.trim();
    final label = variantName != null && variantName.isNotEmpty
        ? variantName
        : itemName.isNotEmpty
            ? itemName
            : 'Catalog item media';

    return MediaFileRef(
      fileId: fileId,
      fieldKey: variantFileId == fileId ? 'variant.image_file_id' : 'catalog_media.file_id',
      label: label,
    );
  }

  MediaFileRef? get _detailMediaFileRef {
    final variantLargeFileId = variant?.imageLargeFileId?.trim();
    final itemLargeFileId = item.mediaLargeFileId?.trim();
    final fileId = variantLargeFileId != null && variantLargeFileId.isNotEmpty
        ? variantLargeFileId
        : itemLargeFileId != null && itemLargeFileId.isNotEmpty
            ? itemLargeFileId
            : null;
    if (fileId == null) return null;

    final variantDisplayName = variant?.displayName;
    final variantName = variantDisplayName?.trim();
    final itemName = item.displayName.trim();
    final label = variantName != null && variantName.isNotEmpty
        ? variantName
        : itemName.isNotEmpty
            ? itemName
            : 'Catalog item media';

    return MediaFileRef(
      fileId: fileId,
      fieldKey: variantLargeFileId == fileId ? 'variant.image_large_file_id' : 'catalog_media.media_large_file_id',
      label: label,
    );
  }
}

class _CatalogOptionMediaFrame extends StatefulWidget {
  const _CatalogOptionMediaFrame({
    required this.mediaRef,
    required this.detailMediaRef,
    required this.repository,
    this.size = 104,
    this.showPreviewAction = true,
  });

  final MediaFileRef mediaRef;
  final MediaFileRef detailMediaRef;
  final AdminResourceRepository repository;
  final double size;
  final bool showPreviewAction;

  @override
  State<_CatalogOptionMediaFrame> createState() => _CatalogOptionMediaFrameState();
}

class _CatalogOptionMediaFrameState extends State<_CatalogOptionMediaFrame> {
  late Future<ApiBinaryResponse> _imageFuture;

  @override
  void initState() {
    super.initState();
    _imageFuture = _catalogMediaFuture(widget.repository, widget.mediaRef.fileId);
  }

  @override
  void didUpdateWidget(covariant _CatalogOptionMediaFrame oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.mediaRef.fileId != widget.mediaRef.fileId) {
      _imageFuture = _catalogMediaFuture(widget.repository, widget.mediaRef.fileId);
    }
  }

  void _openPreview() {
    showDialog<void>(
      context: context,
      builder: (_) => MediaPreviewDialog(
        repository: widget.repository,
        files: [widget.detailMediaRef],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: _openPreview,
      child: Container(
        width: widget.size,
        height: widget.size,
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: colorScheme.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: Theme.of(context).dividerColor),
        ),
        child: Stack(
          fit: StackFit.expand,
          children: [
            FutureBuilder<ApiBinaryResponse>(
              future: _imageFuture,
              builder: (context, snapshot) {
                if (snapshot.connectionState != ConnectionState.done) {
                  return const Center(
                    child: SizedBox(
                      width: 22,
                      height: 22,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  );
                }

                final response = snapshot.data;
                if (snapshot.hasError || response == null || response.bytes.isEmpty) {
                  return const Center(child: Icon(Icons.broken_image_outlined));
                }

                return Padding(
                  padding: const EdgeInsets.all(6),
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Image.memory(
                      response.bytes,
                      errorBuilder: (_, __, ___) => const Center(child: Icon(Icons.broken_image_outlined)),
                    ),
                  ),
                );
              },
            ),
            if (widget.showPreviewAction)
              Positioned(
                top: 4,
                right: 4,
                child: Material(
                  color: colorScheme.surface.withValues(alpha: 0.84),
                  borderRadius: BorderRadius.circular(18),
                  child: IconButton(
                    visualDensity: VisualDensity.compact,
                    iconSize: 18,
                    tooltip: 'Preview media',
                    onPressed: _openPreview,
                    icon: const Icon(Icons.open_in_full_rounded),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _SelectedOptionsTable extends StatelessWidget {
  const _SelectedOptionsTable({
    this.isEinzelteile = false,
    required this.contextData,
    required this.mediaRepository,
    required this.options,
    required this.optionDiagnostics,
    required this.onQuantityChanged,
    required this.onEdit,
    required this.onRemove,
  });

  final bool isEinzelteile;
  final CalculatorContext contextData;
  final AdminResourceRepository mediaRepository;
  final List<CalculatorSelectedOption> options;
  final List<Map<String, dynamic>> optionDiagnostics;
  final void Function(int index, num quantity) onQuantityChanged;
  final ValueChanged<int> onEdit;
  final ValueChanged<int> onRemove;

  @override
  Widget build(BuildContext context) {
    if (options.isEmpty) {
      return _HintCard(
        icon: Icons.tune_outlined,
        title: 'No options selected',
        text: isEinzelteile ? 'Mindestens eine Position hinzufügen.' : 'The selected base matrix will still calculate the base system price. Additional catalog positions can be added above.',
      );
    }

    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _optionTableHeader(context),
            const Divider(height: 1),
            for (var i = 0; i < options.length; i++) ...[
              _selectedOptionRow(context, i),
              if (i < options.length - 1) const Divider(height: 1),
            ],
          ],
        ),
      ),
    );
  }

  Widget _optionTableHeader(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _cell(context, const Text('Media'), width: 48, header: true),
          _cell(context, const Text('Profile no'), width: 74, header: true),
          _cell(context, const Text('Name / additional handling'), flex: 5, header: true),
          if (isEinzelteile) _cell(context, const Text('Length'), width: 88, header: true),
          if (isEinzelteile) _cell(context, const Text('Original color'), width: 95, header: true),
          _cell(context, const Text('Qty'), width: 64, header: true),
          _cell(context, const Text('Unit'), width: 52, header: true),
          _cell(context, const Text('Option info'), width: 132, header: true),
          _cell(context, const Text('Price'), width: 84, header: true),
          if (isEinzelteile) const SizedBox(width: 40),
          const SizedBox(width: 40),
        ],
      ),
    );
  }

  Widget _selectedOptionRow(BuildContext context, int index) {
    final option = options[index];
    final item = _findItem(option.catalogItemId);
    final variant = _findVariant(option.catalogVariantId);
    final diagnostic = _diagnosticFor(index, option);
    final profileNo = variant?.profileNo ?? item?.profileNo ?? diagnostic?['profile_no'];
    final name = _selectedOptionName(item, variant, option);
    final availableHandlings = item == null
        ? const <CalculatorAdditionalHandlingOption>[]
        : contextData.additionalHandlingByParentItemId[item.id] ?? const <CalculatorAdditionalHandlingOption>[];
    final unitCode = option.salesUnitCode
        ?? diagnostic?['requested_unit_code']?.toString()
        ?? variant?.defaultSalesUnitCode
        ?? item?.defaultSalesUnitCode
        ?? item?.measureTypeCode
        ?? diagnostic?['unit_code']?.toString()
        ?? 'piece';
    final salesNote = diagnostic?['sales_note']?.toString();
    final displaySalesNote = !isEinzelteile || salesNote == null
        ? salesNote
        : salesNote.split(' · ').where((part) {
            final lower = part.trimLeft().toLowerCase();
            return !lower.startsWith('zuschnitt') && !lower.startsWith('rest');
          }).join(' · ');
    final optionTextParts = [
      if (!isEinzelteile && variant?.colorName != null) variant!.colorName!,
      if (!isEinzelteile && _formatLengthMm(variant?.lengthMm) != null) _formatLengthMm(variant?.lengthMm),
      if (displaySalesNote != null && displaySalesNote.isNotEmpty) displaySalesNote,
    ].whereType<String>().where((entry) => entry.isNotEmpty).toList(growable: false);

    void editUnit() => onEdit(index);

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _cell(
            context,
            _CatalogNomenclatureMedia(
              item: item,
              variant: variant,
              repository: mediaRepository,
            ),
            width: 48,
          ),
          _cell(context, Text('${profileNo ?? '—'}'), width: 74),
          _cell(
            context,
            _SelectedOptionNameCell(
              name: name,
              availableHandlings: availableHandlings,
              selectedHandlings: option.additionalHandlings,
              catalogItems: contextData.optionCatalogItems,
              onEdit: editUnit,
              showEditButton: !isEinzelteile,
            ),
            flex: 5,
          ),
          if (isEinzelteile) _cell(context, Text(
            option.lengthMm == null && variant?.lengthMm == null ? '—'
                : '${option.lengthMm ?? variant?.lengthMm} mm'), width: 88),
          if (isEinzelteile) _cell(context, Text(
            variant?.colorName?.trim().isNotEmpty == true ? variant!.colorName!
                : (variant?.colorCode ?? '—')), width: 95),
          _cell(
            context,
            _StableNumberField(
              key: ValueKey('selected-option-qty-$index-${option.catalogItemId ?? option.optionCode ?? ''}-${option.catalogVariantId ?? ''}'),
              value: _formatInputQuantity(option.quantity),
              enabled: true,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: const InputDecoration(isDense: true),
              onChanged: (value) => onQuantityChanged(index, num.tryParse(value.replaceAll(',', '.')) ?? option.quantity),
            ),
            width: 64,
          ),
          _cell(context, Text(_formatUnitLabel(unitCode)), width: 52),
          _cell(
            context,
            _SelectedOptionInfoCell(optionTextParts: optionTextParts),
            width: 132,
          ),
          _cell(context, _SelectedOptionPriceCell(diagnostic: diagnostic), width: 84),
          if (isEinzelteile) SizedBox(width: 40, child: IconButton(
            tooltip: 'Edit option', onPressed: editUnit,
            icon: const Icon(Icons.edit_outlined))),
          SizedBox(
            width: 40,
            child: IconButton(
              tooltip: 'Remove',
              onPressed: () => onRemove(index),
              icon: const Icon(Icons.delete_outline),
            ),
          ),
        ],
      ),
    );
  }

  Widget _cell(
    BuildContext context,
    Widget child, {
    double? width,
    int? flex,
    bool header = false,
  }) {
    final textStyle = header ? Theme.of(context).textTheme.labelMedium : Theme.of(context).textTheme.bodySmall;
    final content = DefaultTextStyle.merge(
      style: textStyle,
      child: Padding(
        padding: const EdgeInsets.only(right: 8),
        child: child,
      ),
    );
    if (width != null) return SizedBox(width: width, child: content);
    return Expanded(flex: flex ?? 1, child: content);
  }

  String _selectedOptionName(
    CalculatorCatalogItemOption? item,
    CalculatorCatalogVariantOption? variant,
    CalculatorSelectedOption option,
  ) {
    final parts = <String?>[
      item?.itemTypeCode,
      item?.name,
      if (!isEinzelteile) variant?.variantSku,
      if (item == null && variant == null) option.optionCode ?? option.catalogVariantId ?? option.catalogItemId ?? 'Option',
    ];
    return _joinDistinctTextParts(parts);
  }

  Map<String, dynamic>? _diagnosticFor(int index, CalculatorSelectedOption option) {
    for (final row in optionDiagnostics) {
      final rowIndex = _num(row['option_index']).toInt();
      if (rowIndex != index) continue;
      final sameItem = '${row['catalog_item_id'] ?? ''}' == (option.catalogItemId ?? '');
      final sameVariant = '${row['catalog_variant_id'] ?? ''}' == (option.catalogVariantId ?? '');
      if (sameItem && sameVariant) return row;
    }
    return null;
  }

  CalculatorCatalogItemOption? _findItem(String? id) {
    if (id == null) return null;
    final item = contextData.optionCatalogItems
        .where((entry) => entry.id == id)
        .cast<CalculatorCatalogItemOption?>()
        .firstOrNull;
    return item ?? (contextData.customPaintCatalogItem?.id == id ? contextData.customPaintCatalogItem : null);
  }

  CalculatorCatalogVariantOption? _findVariant(String? id) {
    if (id == null) return null;
    return contextData.optionCatalogVariants.where((entry) => entry.id == id).cast<CalculatorCatalogVariantOption?>().firstOrNull;
  }

}



String _formatInputQuantity(num value) {
  if (value % 1 == 0) return value.toInt().toString();
  return value.toString();
}

String _formatUnitLabel(String? rawUnit) {
  final unit = rawUnit?.trim();
  if (unit == null || unit.isEmpty) return 'piece';
  switch (unit.toLowerCase()) {
    case 'm':
    case 'meter':
    case 'meters':
    case 'metre':
    case 'metres':
      return 'm';
    case 'mm':
      return 'mm';
    case 'm2':
    case 'sqm':
    case 'square_meter':
    case 'square_meters':
      return 'm²';
    case 'stk':
    case 'stk.':
    case 'st':
    case 'pc':
    case 'pcs':
    case 'piece':
    case 'pieces':
      return 'Stk';
    case 'carton':
    case 'karton':
    case 'box':
    case 'package':
      return 'Karton';
    case 'roll':
    case 'rolle':
      return 'Rolle';
    case 'prozent':
    case 'percent':
    case '%':
      return '%';
    default:
      return unit;
  }
}

class _SelectedOptionNameCell extends StatelessWidget {
  const _SelectedOptionNameCell({
    required this.name,
    required this.availableHandlings,
    required this.selectedHandlings,
    required this.catalogItems,
    required this.onEdit,
    this.showEditButton = true,
  });

  final VoidCallback onEdit;
  final bool showEditButton;
  final String name;
  final List<CalculatorAdditionalHandlingOption> availableHandlings;
  final List<CalculatorSelectedAdditionalHandling> selectedHandlings;
  final List<CalculatorCatalogItemOption> catalogItems;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(child: Text(
          name,
          softWrap: true,
          maxLines: 4,
          overflow: TextOverflow.ellipsis,
          )),
          if (showEditButton) IconButton(tooltip: 'Edit unit / handling', visualDensity: VisualDensity.compact,
            onPressed: onEdit, icon: const Icon(Icons.edit_outlined, size: 16)),
        ]),
        if (selectedHandlings.isNotEmpty) ...[
          const SizedBox(height: 5),
          for (final entry in selectedHandlings)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    Icons.subdirectory_arrow_right,
                    size: 14,
                    color: Theme.of(context).colorScheme.primary,
                  ),
                  const SizedBox(width: 4),
                  Expanded(
                    child: Text(
                      [
                        '${_handlingLabel(entry)} × ${_formatInputQuantity(entry.quantity)}',
                        if (entry.colorCode?.isNotEmpty == true) '→ ${entry.colorCode}',
                        for (final cut in entry.cuts)
                          '${cut.quantity} × ${cut.lengthMm}${cut.widthMm == null ? '' : ' × ${cut.widthMm}'} mm',
                        if (entry.glassL2Mm != null) 'L2 ${entry.glassL2Mm} mm',
                        if ((entry.glassL3Mm ?? 0) > 0) 'L3 ${entry.glassL3Mm} mm',
                      ].join(' · '),
                      softWrap: true,
                      maxLines: 6,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                            color: Theme.of(context).colorScheme.primary,
                          ),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ],
    );
  }

  String _handlingLabel(CalculatorSelectedAdditionalHandling entry) {
    for (final option in availableHandlings) {
      if (option.catalogItemId == entry.catalogItemId) return option.displayName;
    }
    for (final item in catalogItems) {
      if (item.id == entry.catalogItemId) return item.displayName;
    }
    return entry.catalogItemId;
  }
}

class _SelectedOptionInfoCell extends StatelessWidget {
  const _SelectedOptionInfoCell({required this.optionTextParts});

  final List<String> optionTextParts;

  @override
  Widget build(BuildContext context) {
    if (optionTextParts.isEmpty) return const Text('—');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final text in optionTextParts)
          Text(
            text,
            softWrap: true,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
      ],
    );
  }
}

class _SelectedOptionPriceCell extends StatelessWidget {
  const _SelectedOptionPriceCell({required this.diagnostic});

  final Map<String, dynamic>? diagnostic;

  @override
  Widget build(BuildContext context) {
    final row = diagnostic;
    if (row == null) {
      return const Tooltip(
        message: 'Run calculation to resolve option price.',
        child: Icon(Icons.help_outline, size: 18),
      );
    }

    final warning = row['warning'];
    final priceFound = row['price_found'] == true;
    final amount = row['amount'];
    if (!priceFound) {
      return Tooltip(
        message: warning == null ? 'No price found for this option.' : '$warning',
        child: Icon(Icons.warning_amber_outlined, color: Theme.of(context).colorScheme.error, size: 18),
      );
    }

    final priceText = amount == null ? 'OK' : _moneyFormat.format(_num(amount));
    if (warning == null || '$warning'.isEmpty) {
      return Text(priceText);
    }

    return Tooltip(
      message: '$warning',
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(
            child: Text(
              priceText,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          const SizedBox(width: 4),
          Icon(Icons.warning_amber_outlined, color: Theme.of(context).colorScheme.error, size: 16),
        ],
      ),
    );
  }
}

class _SummaryStep extends StatelessWidget {
  const _SummaryStep({
    required this.draft,
    required this.selectedTemplate,
    required this.selectedRoofModel,
    required this.coveringName,
  });

  final CalculatorDraft draft;
  final CalculatorTemplateOption? selectedTemplate;
  final CalculatorOption? selectedRoofModel;
  final String? coveringName;

  @override
  Widget build(BuildContext context) {
    if (draft.isEinzelteile) {
      return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        _SummaryRow('Template', 'Einzelteile'), _SummaryRow('Werk', draft.werk),
        _SummaryRow('Reklamation', draft.reclamation ? 'Ja' : 'Nein'),
        if (draft.reclamation) _SummaryRow(
            'Reklamationsgrund', draft.reclamationReason ?? '—'),
        _SummaryRow('Positionen', '${draft.options.length}'),
        _SummaryRow('Delivery',
            '${draft.handoverTypeCode ?? '—'} · KW ${draft.completionWeek ??
                '—'}'),
        _SummaryRow('Lieferung spätestens',
            _deliveryLatestLabel(draft.deliveryLatestCode) ?? '—'),
        _SummaryRow('Notizen', draft.externalNotes ?? '—'),
      ]);
    }
    final roofCalculation = calculateRoofGeometryForDraft(
      draft: draft,
      template: selectedTemplate,
      model: selectedRoofModel,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Input summary', style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 12),
        _SummaryRow('Template', selectedTemplate?.name ?? '—'),
        _SummaryRow('Price mode', draft.priceMode),
        _SummaryRow('Model', draft.modelCode ?? '—'),
        _SummaryRow('Dimensions', [
          if (draft.widthMm != null) '${draft.widthMm} mm W',
          if (draft.depthMm != null) '${draft.depthMm} mm D',
          if (draft.heightMm != null) '${draft.heightMm} mm H',
        ].join(' × ')),
        _SummaryRow('Covering', coveringName ?? '—'),
        _SummaryRow('Color', draft.colorCode ?? '—'),
        _SummaryRow(
          'Delivery',
          [
            draft.handoverTypeCode,
            if (draft.completionWeek != null)
              'Fertigst. KW ${draft.completionWeek}',
            if (_deliveryLatestLabel(draft.deliveryLatestCode) != null)
              'Lieferung bis spätestens ${_deliveryLatestLabel(draft.deliveryLatestCode)}',
          ]
              .whereType<String>()
              .join(' · '),
        ),
        _SummaryRow('Options', draft.options.isEmpty ? '—' : '${draft.options.length} selected'),
        if (roofCalculation.angleDeg != null)
          _SummaryRow('Roof angle', '${roofCalculation.angleDeg}°'),
        for (final module in roofCalculation.modules) ...[
          _SummaryRow(
            '${_moduleDisplayLabel(module.role, module.moduleIndex)} beams',
            '${module.beamCount} × ${module.beamLengthMm} mm · glass offset ${module.glassCountOffset > 0 ? '+' : ''}${module.glassCountOffset}',
          ),
          _SummaryRow(
            '${_moduleDisplayLabel(module.role, module.moduleIndex)} glass',
            '${module.glassCount} × ${module.glassWidthMm} × ${module.glassLengthMm} mm · ${module.glassAreaM2.toStringAsFixed(1)} m²',
          ),
        ],
        const SizedBox(height: 16),
        const _HintCard(
          icon: Icons.play_arrow_outlined,
          title: 'Run calculation',
          text: 'Click Calculate in the bottom right of this data card. The right panel will show price, options diagnostics, BOM preview, price sources and trace.',
        ),
      ],
    );
  }
}

class _ResultPanel extends StatelessWidget {
  const _ResultPanel({
    required this.resultAsync,
    required this.draft,
    required this.calculatorContext,
    required this.roofModelState,
    required this.selectedStep,
    required this.highlightedModuleIndex,
    required this.highlightedGlassFieldIndex,
    required this.highlightedManufacturingFieldKind,
    required this.mediaRepository,
    required this.onSaveQuote,
    required this.onReloadQuote,
    required this.documentsRepository,
    required this.onQuoteSubmitted,
    required this.onQuoteStatusChanged,
    required this.isSavingQuote,
    required this.calculationNumber,
    required this.isCalculationSaved,
    required this.needsRecalculation,
    this.loadedQuote,
    this.savedQuote,
  });

  final AsyncValue<CalculatorResult?> resultAsync;
  final CalculatorDraft draft;
  final CalculatorContext calculatorContext;
  final _RoofModelStepState roofModelState;
  final int selectedStep;
  final int? highlightedModuleIndex;
  final int? highlightedGlassFieldIndex;
  final String? highlightedManufacturingFieldKind;
  final AdminResourceRepository mediaRepository;
  final LoadedQuote? loadedQuote;
  final VoidCallback onSaveQuote;
  final VoidCallback onReloadQuote;
  final CalculatorRepository documentsRepository;
  final Future<void> Function(QuoteSubmitResult result) onQuoteSubmitted;
  final Future<void> Function(QuoteStatusChangeResult result)
      onQuoteStatusChanged;
  final bool isSavingQuote;
  final String? calculationNumber;
  final bool isCalculationSaved;
  final bool needsRecalculation;
  final SavedQuote? savedQuote;

  bool get _showPreviewTab {
    if (draft.isEinzelteile) return true;
    final modelIndex = _steps.indexWhere((step) => step.key == 'model');
    return loadedQuote != null ||
        (roofModelState.required && modelIndex >= 0 && selectedStep >= modelIndex);
  }

  // Without a saved, unchanged quote the 3D view shows the GLB of the current calculation (drawn after calculate and
  // after closing "Rinnenstöße und Pfosten", not stored).
  CalculatorResult? get _glbCalculation =>
      needsRecalculation || draft.isEinzelteile ? null : resultAsync.asData?.value;

  Future<Map<String, dynamic>> Function()? get _generateGlb {
    final quoteId = loadedQuote?.id ?? savedQuote?.id;
    if ((quoteId ?? '').isEmpty || !isCalculationSaved || needsRecalculation) {
      final result = _glbCalculation;
      return result == null ? null : () => documentsRepository.renderCalculationGlb(result.raw);
    }
    return () => documentsRepository.generateGlb(quoteId!);
  }

  Future<QuoteIntegrationJob?> Function(String jobId)? get _awaitGlbJob {
    final quoteId = loadedQuote?.id ?? savedQuote?.id;
    if ((quoteId ?? '').isEmpty) return null;
    return (jobId) => documentsRepository.waitForBackgroundJob(
          quoteId!,
          jobId,
          timeout: const Duration(minutes: 30),
        );
  }

  Future<bool> Function()? get _checkGeneratedGlb {
    final quoteId = loadedQuote?.id ?? savedQuote?.id;
    if ((quoteId ?? '').isEmpty || !isCalculationSaved || needsRecalculation) {
      return null;
    }
    final quoteRevision = savedQuote?.createdAt ?? loadedQuote?.createdAt;
    final quoteRevisionAt = quoteRevision == null
        ? null
        : DateTime.tryParse(quoteRevision)?.toUtc();
    return () async {
      final overview = await documentsRepository.fetchQuoteIntegrations(quoteId!);
      return overview.jobs.any((job) {
        if (job.operationCode != 'generate_glb' || job.statusCode != 'succeeded') {
          return false;
        }
        final jobCreatedAt = DateTime.tryParse(job.createdAt)?.toUtc();
        return quoteRevisionAt == null ||
            jobCreatedAt == null ||
            !jobCreatedAt.isBefore(quoteRevisionAt);
      });
    };
  }

  String? get _glbStatusKey {
    final quoteId = loadedQuote?.id ?? savedQuote?.id;
    if ((quoteId ?? '').isNotEmpty && isCalculationSaved && !needsRecalculation) return '$quoteId:1:0';
    final result = _glbCalculation;
    return result == null ? null : 'calculation:${identityHashCode(result)}'; // a new result: calculate, posts dialog
  }

  @override
  Widget build(BuildContext context) {
    final showPreviewTab = _showPreviewTab;
    // Keyed on the loaded quote identity + its server revision, not on the
    // object instance: a background status update creates a new LoadedQuote
    // instance for the same revision and must not reset the result tabs.
    final keyedQuote = loadedQuote;
    final resultTabsKey = keyedQuote == null
        ? const ValueKey<String>('calculator-result-tabs')
        : ValueKey<String>(
            'calculator-result-tabs:${keyedQuote.id}:${keyedQuote.createdAt ?? ''}',
          );

    return Card(
      clipBehavior: Clip.antiAlias,
      child: resultAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (error, _) => _failedCalculationPanel(context, error, showPreviewTab),
        data: (result) {
          if (result == null && !showPreviewTab) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(child: _noCalculationTab()),
                const Divider(height: 1),
                _ResultActions(
                  canSaveQuote: false,
                  saveBlockedReason: 'Calculate the configuration before saving',
                  inPlaceSaveMode: null,
                  isSavingQuote: isSavingQuote,
                  savedQuote: savedQuote,
                  canPrint: loadedQuote != null || savedQuote != null,
                  onSaveQuote: onSaveQuote,
                  onReloadQuote: onReloadQuote,
                  quoteId: loadedQuote?.id ?? savedQuote?.id,
                  buyerOrganizationId: loadedQuote?.buyerOrganizationId ?? draft.organizationId,
                  documentsRepository: documentsRepository,
                ),
              ],
            );
          }

          if (result == null) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: DefaultTabController(
                    key: resultTabsKey,
                    length: 2,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const TabBar(
                          isScrollable: true,
                          tabs: [
                            Tab(text: 'Preview'),
                            Tab(text: 'Result'),
                          ],
                        ),
                        Expanded(
                          child: ColoredBox(
                            color: Theme.of(context).colorScheme.surface,
                            child: TabBarView(
                              children: [
                                _GeometryPreviewTab(
                                  draft: draft,
                                  calculatorContext: calculatorContext,
                                  roofModelState: roofModelState,
                                  mediaRepository: mediaRepository,
                                  onGenerateGlb: _generateGlb,
                                  onAwaitGlbJob: _awaitGlbJob,
                                  onCheckGeneratedGlb: _checkGeneratedGlb,
                                  glbStatusKey: _glbStatusKey,
                                  savedInput: loadedQuote?.input,
                                  calculationNumber: calculationNumber,
                                  calculationSavedAt: savedQuote?.createdAt ?? loadedQuote?.createdAt,
                                  highlightedModuleIndex: highlightedModuleIndex,
                                  highlightedGlassFieldIndex: highlightedGlassFieldIndex,
                                  highlightedManufacturingFieldKind: highlightedManufacturingFieldKind,
                                ),
                                _noCalculationTab(),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const Divider(height: 1),
                _ResultActions(
                  canSaveQuote: false,
                  saveBlockedReason: 'Calculate the configuration before saving',
                  inPlaceSaveMode: null,
                  isSavingQuote: isSavingQuote,
                  savedQuote: savedQuote,
                  canPrint: loadedQuote != null || savedQuote != null,
                  onSaveQuote: onSaveQuote,
                  onReloadQuote: onReloadQuote,
                  quoteId: loadedQuote?.id ?? savedQuote?.id,
                  buyerOrganizationId: loadedQuote?.buyerOrganizationId ?? draft.organizationId,
                  documentsRepository: documentsRepository,
                ),
              ],
            );
          }

          final hasB2bCommercialView = result.hasB2bCommercialView;
          final resultTabCount = (showPreviewTab ? 8 : 7) + (hasB2bCommercialView ? 1 : 0);

          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: DefaultTabController(
                  key: resultTabsKey,
                  length: resultTabCount,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(18, 16, 18, 8),
                        child: _PriceHeader(
                          result: result,
                          draft: draft,
                          selectedTemplate: calculatorContext.templates
                              .where((template) => template.id == draft.templateId)
                              .firstOrNull,
                          calculatorContext: calculatorContext,
                          needsRecalculation: needsRecalculation,
                          quoteId: loadedQuote?.id ?? savedQuote?.id,
                          quoteStatusCode: loadedQuote?.statusCode ?? savedQuote?.statusCode ?? 'draft',
                          // The Submit rules of quote_status_transitions decide on the server (Angebot from calculated);
                          // a draft is emailed only to the current employee (draft_internal).
                          canSubmit: isCalculationSaved &&
                              !needsRecalculation &&
                              result.status == 'valid',
                          repository: documentsRepository,
                          onQuoteSubmitted: onQuoteSubmitted,
                          onQuoteStatusChanged: onQuoteStatusChanged,
                        ),
                      ),
                      TabBar(
                        isScrollable: true,
                        tabs: [
                          if (showPreviewTab) const Tab(text: 'Preview'),
                          const Tab(text: 'Lines'),
                          if (hasB2bCommercialView) const Tab(text: 'B2B Lines'),
                          const Tab(text: 'BOM'),
                          const Tab(text: 'Reserve'),
                          const Tab(text: 'Integrations'),
                          const Tab(text: 'Sources'),
                          const Tab(text: 'Trace'),
                          const Tab(text: 'JSON'),
                        ],
                      ),
                      Expanded(
                        child: ColoredBox(
                          color: Theme.of(context).colorScheme.surface,
                          child: TabBarView(
                            children: [
                              if (showPreviewTab)
                                _GeometryPreviewTab(
                                  draft: draft,
                                  calculatorContext: calculatorContext,
                                  roofModelState: roofModelState,
                                  mediaRepository: mediaRepository,
                                  onGenerateGlb: _generateGlb,
                                  onAwaitGlbJob: _awaitGlbJob,
                                  onCheckGeneratedGlb: _checkGeneratedGlb,
                                  glbStatusKey: _glbStatusKey,
                                  result: result,
                                  savedInput: loadedQuote?.input,
                                  calculationNumber: calculationNumber,
                                  calculationSavedAt: savedQuote?.createdAt ?? loadedQuote?.createdAt,
                                  highlightedModuleIndex: highlightedModuleIndex,
                                  highlightedGlassFieldIndex: highlightedGlassFieldIndex,
                                  highlightedManufacturingFieldKind: highlightedManufacturingFieldKind,
                                ),
                              _LinesTab(result: result),
                              if (hasB2bCommercialView)
                                _LinesTab(
                                  result: result,
                                  lines: result.b2bVisibleLines,
                                ),
                              _BomTab(result: result),
                              ReserveMaterialsView(
                                items: result.reserveItems,
                                warnings: result.reserveWarnings,
                              ),
                              QuoteIntegrationsTab(
                                quoteId: loadedQuote?.id ?? savedQuote?.id,
                                repository: documentsRepository,
                              ),
                              _ScrollableResultCard(child: JsonViewCard(title: 'Price sources', data: result.sources)),
                              _SimpleRowsTab(rows: result.trace, empty: 'No trace.'),
                              _ScrollableResultCard(child: JsonViewCard(title: 'Raw calculation result', data: result.raw)),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const Divider(height: 1),
              _ResultActions(
                canSaveQuote: !needsRecalculation,
                saveBlockedReason: needsRecalculation
                    ? 'Recalculate: the configuration changed after the last calculation'
                    : null,
                inPlaceSaveMode: draft.inPlaceSaveModeFor(loadedQuote),
                isSavingQuote: isSavingQuote,
                savedQuote: savedQuote,
                canPrint: loadedQuote != null || savedQuote != null,
                onSaveQuote: onSaveQuote,
                onReloadQuote: onReloadQuote,
                quoteId: loadedQuote?.id ?? savedQuote?.id,
                buyerOrganizationId: loadedQuote?.buyerOrganizationId ?? draft.organizationId,
                documentsRepository: documentsRepository,
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _failedCalculationPanel(BuildContext context, Object error, bool showPreviewTab) {
    final message = error is ApiException ? error.displayMessage : '$error';
    final errorJson = <String, dynamic>{
      'status': 'failed',
      'message': message,
    };
    final traceRows = <Map<String, dynamic>>[
      {
        'step': 'calculation_failed',
        'message': message,
      },
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _CalculationErrorBanner(message: message),
        Expanded(
          child: DefaultTabController(
            length: showPreviewTab ? 8 : 7,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TabBar(
                  isScrollable: true,
                  tabs: [
                    if (showPreviewTab) const Tab(text: 'Preview'),
                    const Tab(text: 'Lines'),
                    const Tab(text: 'BOM'),
                    const Tab(text: 'Reserve'),
                    const Tab(text: 'Integrations'),
                    const Tab(text: 'Sources'),
                    const Tab(text: 'Trace'),
                    const Tab(text: 'JSON'),
                  ],
                ),
                Expanded(
                  child: ColoredBox(
                    color: Theme.of(context).colorScheme.surface,
                    child: TabBarView(
                      children: [
                        if (showPreviewTab)
                          _GeometryPreviewTab(
                            draft: draft,
                            calculatorContext: calculatorContext,
                            roofModelState: roofModelState,
                            mediaRepository: mediaRepository,
                            onGenerateGlb: _generateGlb,
                            onAwaitGlbJob: _awaitGlbJob,
                            onCheckGeneratedGlb: _checkGeneratedGlb,
                            glbStatusKey: _glbStatusKey,
                            calculationNumber: calculationNumber,
                            calculationSavedAt: savedQuote?.createdAt ?? loadedQuote?.createdAt,
                            highlightedModuleIndex: highlightedModuleIndex,
                            highlightedGlassFieldIndex: highlightedGlassFieldIndex,
                            highlightedManufacturingFieldKind: highlightedManufacturingFieldKind,
                          ),
                        const Center(child: Text('No price lines were generated because calculation failed.')),
                        const Center(child: Text('No BOM lines were generated because calculation failed.')),
                        const ReserveMaterialsView(items: []),
                        QuoteIntegrationsTab(
                          quoteId: loadedQuote?.id ?? savedQuote?.id,
                          repository: documentsRepository,
                        ),
                        _ScrollableResultCard(child: JsonViewCard(title: 'Price sources', data: errorJson)),
                        _SimpleRowsTab(rows: traceRows, empty: 'No trace.'),
                        _ScrollableResultCard(child: JsonViewCard(title: 'Raw calculation error', data: errorJson)),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        const Divider(height: 1),
        _ResultActions(
          canSaveQuote: false,
          saveBlockedReason: 'The last calculation failed; fix the configuration and recalculate',
          inPlaceSaveMode: draft.inPlaceSaveModeFor(loadedQuote),
          isSavingQuote: isSavingQuote,
          savedQuote: savedQuote,
          canPrint: loadedQuote != null || savedQuote != null,
          onSaveQuote: onSaveQuote,
          onReloadQuote: onReloadQuote,
          quoteId: loadedQuote?.id ?? savedQuote?.id,
          buyerOrganizationId: loadedQuote?.buyerOrganizationId ?? draft.organizationId,
          documentsRepository: documentsRepository,
        ),
      ],
    );
  }

  Widget _noCalculationTab() {
    return const Padding(
      padding: EdgeInsets.all(20),
      child: _HintCard(
        icon: Icons.calculate_outlined,
        title: 'No calculation yet',
        text: 'Fill the steps and run Calculate. Internal result will include sources, options diagnostics, BOM and trace.',
      ),
    );
  }
}

class _CalculationErrorBanner extends StatelessWidget {
  const _CalculationErrorBanner({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return ColoredBox(
      color: colorScheme.errorContainer,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.error_outline, color: colorScheme.onErrorContainer),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Calculation failed',
                    style: Theme.of(context).textTheme.titleSmall?.copyWith(
                          color: colorScheme.onErrorContainer,
                        ),
                  ),
                ),
                TextButton.icon(
                  onPressed: () {
                    Clipboard.setData(ClipboardData(text: message));
                    showTopNotification(
                      context,
                      'Calculation error copied.',
                      type: TopNotificationType.success,
                    );
                  },
                  icon: const Icon(Icons.copy, size: 16),
                  label: const Text('Copy'),
                ),
              ],
            ),
            const SizedBox(height: 6),
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 116),
              child: SingleChildScrollView(
                child: SelectableText(
                  message,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: colorScheme.onErrorContainer,
                      ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _GeometryPreviewRenderData {
  const _GeometryPreviewRenderData({
    required this.selectedModel,
    required this.roofCalculation,
    required this.postCount,
    required this.coveringName,
    required this.coveringSummary,
  });

  final CalculatorOption? selectedModel;
  final RoofGeometryCalculation roofCalculation;
  final int postCount;
  final String? coveringName;
  final String? coveringSummary;
}

String? _geometryPreviewCoveringSummary(CalculatorResult? result) =>
    geometryPreviewGlassSummary(
      result?.glassLines ?? const <Map<String, dynamic>>[],
    );

_GeometryPreviewRenderData _geometryPreviewRenderDataFor({
  required CalculatorDraft draft,
  required CalculatorContext calculatorContext,
  required _RoofModelStepState roofModelState,
  CalculatorResult? result,
}) {
  final selectedModel = roofModelState.options
      .where((option) => option.code == draft.modelCode)
      .cast<CalculatorOption?>()
      .firstOrNull;
  final selectedTemplate = calculatorContext.templates
      .where((template) => template.id == draft.templateId)
      .cast<CalculatorTemplateOption?>()
      .firstOrNull;
  final localRoofCalculation = calculateRoofGeometryForDraft(
    draft: draft,
    template: selectedTemplate,
    model: selectedModel,
  );
  final serverRoofCalculation = result == null
      ? null
      : roofGeometryCalculationFromSources(result.sources);
  final roofCalculation = serverRoofCalculation ?? localRoofCalculation;
  // Keep local geometry responsive until a server calculation is available.
  final serverPostCount = serverRoofCalculation?.postCount ?? 0;
  final calculatedPostCount = serverPostCount > 0
      ? serverPostCount
      : roofCalculation.postCount;
  final postCount = geometryPreviewPostCount(
    calculatedPostCount: calculatedPostCount,
    modules: draft.setContents,
    effectiveSetBom: result?.effectiveSetBom,
    manualBom: result?.manualBom,
  );
  final glassCatalogName = result?.glassLines
      .map((line) => _firstString(line['catalog_name'], line['catalogName']))
      .whereType<String>()
      .firstOrNull;
  final coveringName = glassCatalogName ??
      _coveringDisplayName(
        calculatorContext.references['tds_glass_covering'] ?? const [],
        draft.coveringCode,
      );
  final coveringSummary = _geometryPreviewCoveringSummary(result);

  return _GeometryPreviewRenderData(
    selectedModel: selectedModel,
    roofCalculation: roofCalculation,
    postCount: postCount,
    coveringName: coveringName,
    coveringSummary: coveringSummary,
  );
}

class _GeometryPreviewTab extends ConsumerWidget {
  const _GeometryPreviewTab({
    required this.draft,
    required this.calculatorContext,
    required this.roofModelState,
    required this.mediaRepository,
    this.result,
    this.onGenerateGlb,
    this.onAwaitGlbJob,
    this.onCheckGeneratedGlb,
    this.glbStatusKey,
    this.savedInput,
    this.calculationNumber,
    this.calculationSavedAt,
    this.highlightedModuleIndex,
    this.highlightedGlassFieldIndex,
    this.highlightedManufacturingFieldKind,
  });

  final CalculatorDraft draft;
  final CalculatorContext calculatorContext;
  final _RoofModelStepState roofModelState;
  final AdminResourceRepository mediaRepository;
  final CalculatorResult? result;
  final Future<Map<String, dynamic>> Function()? onGenerateGlb;
  final Future<QuoteIntegrationJob?> Function(String jobId)? onAwaitGlbJob;
  final Future<bool> Function()? onCheckGeneratedGlb;
  final String? glbStatusKey;
  final Map<String, dynamic>? savedInput;
  final String? calculationNumber;
  final String? calculationSavedAt;
  final int? highlightedModuleIndex;
  final int? highlightedGlassFieldIndex;
  final String? highlightedManufacturingFieldKind;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final selectedTemplate = calculatorContext.templates
        .where((template) => template.id == draft.templateId).firstOrNull;
    if (draft.isEinzelteile) {
      return _EinzelteilePreview(
          draft: draft,
          contextData: calculatorContext,
          mediaRepository: mediaRepository,
          template: selectedTemplate);
    }
    if (selectedTemplate?.geometryPreviewIsRoof == false) {
      return _ScrollableResultCard(child: TemplateGeometryPreview(
        title: selectedTemplate?.name ?? 'Template',
        mediaRepository: mediaRepository,
        mediaFileId: selectedTemplate?.geometryPreviewImageEnabled == true
            ? selectedTemplate?.geometryPreviewMediaFileId : null));
    }
    final previewData = _geometryPreviewRenderDataFor(
      draft: draft,
      calculatorContext: calculatorContext,
      roofModelState: roofModelState,
      result: result,
    );
    final markiseSegments = _geometryPreviewMarkiseSegments(
      draft: draft,
      calculatorContext: calculatorContext,
      roofCalculation: previewData.roofCalculation,
      result: result,
    );
    final colorPreview = _colorPreviewDataFor(calculatorContext, draft.colorCode);
    final dealerOption = _calculatorOrganizationOption(
      calculatorContext,
      draft.organizationId,
    );
    final b2bOption = _calculatorRelatedCustomerOption(
      calculatorContext,
      draft.relatedCustomerId,
    );
    final dealerContact = _calculatorContactForOption(dealerOption);
    final previewContact = b2bOption == null
        ? dealerContact
        : _calculatorContactForOption(b2bOption);
    final dealerPreviewName = _calculatorPartyShortCustomerLabel(dealerOption);
    final b2bPreviewName = b2bOption == null
        ? null
        : _calculatorPartyShortCustomerLabel(b2bOption);
    final draftHandoverTypeCode = draft.handoverTypeCode?.trim();
    final savedHandoverTypeCode = (savedInput?['handover_type_code'] ?? savedInput?['handoverTypeCode'])
        ?.toString()
        .trim();
    final effectiveHandoverTypeCode = draftHandoverTypeCode?.isNotEmpty == true
        ? draftHandoverTypeCode
        : (savedHandoverTypeCode?.isNotEmpty == true ? savedHandoverTypeCode : null);
    final savedCompletionWeek = _intFromFlexible(
      savedInput?['completion_week'] ?? savedInput?['completionWeek'],
    );
    final effectiveCompletionWeek = draft.completionWeek ?? savedCompletionWeek;
    final handover = (calculatorContext.references['handover_types'] ?? const [])
        .where(
          (option) => option.code == effectiveHandoverTypeCode || option.id == effectiveHandoverTypeCode,
        )
        .cast<CalculatorOption?>()
        .firstOrNull;
    final modelCode = draft.modelCode?.trim();
    final hasModel = modelCode != null && modelCode.isNotEmpty;

    return _ScrollableResultCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (!hasModel && selectedTemplate?.geometryPreviewImageEnabled == true &&
              selectedTemplate?.geometryPreviewMediaFileId != null)
            TemplateGeometryPreview(
              title: selectedTemplate?.name ?? 'Template',
              mediaRepository: mediaRepository,
              mediaFileId: selectedTemplate?.geometryPreviewMediaFileId),
          if (!hasModel && (selectedTemplate?.geometryPreviewImageEnabled != true ||
              selectedTemplate?.geometryPreviewMediaFileId == null))
            const _HintCard(
              icon: Icons.view_in_ar_outlined,
              title: 'No roof type selected',
              text: 'Select a model to show the geometry preview.',
            ),
          if (hasModel)
            ModelGeometryPreview(
              modelCode: draft.modelCode,
              modelLabel: previewData.selectedModel?.label,
              mediaRepository: mediaRepository,
              customMediaFileId: selectedTemplate?.geometryPreviewImageEnabled == true
                  ? selectedTemplate?.geometryPreviewMediaFileId : null,
              onGenerateGlb: onGenerateGlb,
              onAwaitGlbJob: onAwaitGlbJob,
              onCheckGeneratedGlb: onCheckGeneratedGlb,
              glbStatusKey: glbStatusKey,
              defaultView: GeometryPreviewView.fromCode(calculatorContext.previewDefaultView),
              serverRoofCalculation: calculatorContext.previewRoofRenderer == 'server' ? result?.raw : null,
              widthMm: draft.widthMm,
              depthMm: draft.depthMm,
              heightMm: draft.heightMm,
              defaultHeightMm: selectedTemplate?.defaultHeightMm,
              geometryParams: geometryPreviewParamsFromDraft(draft),
              modules: draft.setContents,
              moduleRoles: _moduleRolesFor(previewData.selectedModel),
              calculatedModules: previewData.roofCalculation.modules,
              calculationNumber: calculationNumber,
              korrekturNo: ref.watch(loadedQuoteProvider)?.korrekturNo ?? 0,
              calculationSavedAt: calculationSavedAt,
              buyerName: dealerPreviewName,
              b2bPartnerName: b2bPreviewName,
              buyerContactName: previewContact.contactName,
              buyerEmail: previewContact.email,
              buyerPhone: previewContact.phone,
              weights: result?.weights ?? const {},
              deliveryName: handover?.label ?? effectiveHandoverTypeCode,
              completionWeek: effectiveCompletionWeek,
              colorCode: colorPreview?.displayCode,
              colorSwatchColor: colorPreview?.color,
              isSpecialColor: colorPreview != null && !colorPreview.isStandard,
              coveringName: previewData.coveringName,
              coveringSummary: previewData.coveringSummary,
              markiseSegments: markiseSegments,
              staticBeam: previewData.roofCalculation.staticBeam,
              wallMounted: draft.wallMounted,
              postCount: previewData.postCount,
              quoteNotes: draft.externalNotes,
              warnings: result == null
                  ? const []
                  : _flattenWarningMessages(
                      _calculatorWarningMessagesByStep(
                        draft: draft,
                        result: result,
                      ),
                    ),
              highlightedModuleIndex: highlightedModuleIndex,
              highlightedGlassFieldIndex: highlightedGlassFieldIndex,
              highlightedManufacturingFieldKind: highlightedManufacturingFieldKind,
              roofAngleDeg: previewData.roofCalculation.angleDeg ?? draft.roofAngleDeg,
              rearHeightMm: draft.roofRearHeightMm ?? draft.heightMm,
              frontHeightMm: draft.roofFrontHeightMm,
              roofParameters: selectedTemplate?.roofParameters ?? const {},
            ),
        ],
      ),
    );
  }
}

class _ResultActions extends StatelessWidget {
  const _ResultActions({
    required this.canSaveQuote,
    required this.inPlaceSaveMode,
    required this.isSavingQuote,
    required this.savedQuote,
    required this.canPrint,
    required this.onSaveQuote,
    required this.onReloadQuote,
    required this.quoteId,
    required this.documentsRepository,
    this.buyerOrganizationId,
    this.saveBlockedReason,
  });

  final String? saveBlockedReason;
  final bool canSaveQuote;
  final SaveQuoteMode? inPlaceSaveMode;
  final bool isSavingQuote;
  final SavedQuote? savedQuote;
  final bool canPrint;
  final VoidCallback onSaveQuote;
  final VoidCallback onReloadQuote;
  final String? quoteId;
  final String? buyerOrganizationId;
  final CalculatorRepository documentsRepository;

  @override
  Widget build(BuildContext context) {
    final blockedReason = canSaveQuote ? null : saveBlockedReason;
    final hint = blockedReason ?? (inPlaceSaveMode == null ? 'As New' : 'As New / ${inPlaceSaveMode!.label}');
    return Padding(
      padding: const EdgeInsets.all(12),
      child: Row(
        children: [
          if (savedQuote != null && blockedReason == null)
            Expanded(
              child: Text(
                'Saved quote: ${savedQuote!.quoteNo}',
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodySmall,
              ),
            )
          else
            Expanded(
              child: Text(
                hint,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: blockedReason == null
                          ? null
                          : Theme.of(context).colorScheme.error,
                    ),
              ),
            ),
          if ((quoteId ?? '').isNotEmpty) ...[
            IconButton(
              tooltip: 'Reload the saved quote',
              onPressed: isSavingQuote ? null : onReloadQuote,
              icon: const Icon(Icons.restore),
            ),
            const SizedBox(width: 4),
          ],
          OutlinedButton.icon(
            onPressed: canSaveQuote && !isSavingQuote ? onSaveQuote : null,
            icon: isSavingQuote
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.save_outlined),
            label: const Text('save quote'),
          ),
          if ((quoteId ?? '').isNotEmpty) ...[
            const SizedBox(width: 8),
            _ResultRelatedButton(
              quoteId: quoteId!,
              buyerOrganizationId: buyerOrganizationId,
            ),
          ],
          const SizedBox(width: 8),
          QuoteDocumentsButton(
            quoteId: quoteId ?? '',
            repository: documentsRepository,
            enabled: canPrint && !isSavingQuote && (quoteId ?? '').isNotEmpty,
          ),
        ],
      ),
    );
  }
}


class _ResultRelatedButton extends ConsumerWidget {
  const _ResultRelatedButton({
    required this.quoteId,
    this.buyerOrganizationId,
  });

  final String quoteId;
  final String? buyerOrganizationId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final roleCode = ref.watch(
      authSessionProvider.select((session) => session.roleCode),
    );
    final buyerId = buyerOrganizationId?.trim() ?? '';
    final sourceData = <String, String>{
      'id': quoteId,
      if (buyerId.isNotEmpty) 'buyer_organization_id': buyerId,
    };
    final actions = findResourceByKey('quotes')
        .detailActions
        .where((action) {
          final value = sourceData[action.sourceValueKey]?.trim() ?? '';
          if (value.isEmpty) return false;
          return canRoleAccessAdminResource(
            roleCode,
            findResourceByKey(action.targetResourceKey),
          );
        })
        .toList(growable: false);

    if (actions.isEmpty) return const SizedBox.shrink();

    return PopupMenuButton<AdminDetailAction>(
      tooltip: 'Open related section',
      onSelected: (action) {
        final value = sourceData[action.sourceValueKey]?.trim() ?? '';
        if (value.isEmpty) return;
        final filters = {
          action.filterKey: value,
          ...action.extraFilters,
        };
        ref.read(selectedResourceProvider.notifier).select(
          action.targetResourceKey,
          updateUrl: false,
        );
        ref
            .read(resourceBrowserProvider(action.targetResourceKey).notifier)
            .openWithFilters(
              filters,
              selectedId: action.selectTargetRow ? value : null,
            );
      },
      itemBuilder: (context) => [
        for (final action in actions)
          PopupMenuItem<AdminDetailAction>(
            value: action,
            child: Row(
              children: [
                Icon(action.icon, size: 18),
                const SizedBox(width: 12),
                Flexible(child: Text(action.label)),
              ],
            ),
          ),
      ],
      child: IgnorePointer(
        child: OutlinedButton.icon(
          onPressed: () {},
          icon: const Icon(Icons.account_tree_outlined, size: 18),
          label: const Text('Related'),
        ),
      ),
    );
  }
}


class _SaveQuoteModeDialog extends StatelessWidget {
  const _SaveQuoteModeDialog({
    required this.loadedQuote,
    required this.inPlaceMode,
  });

  final LoadedQuote? loadedQuote;
  // Overwrite (draft) / Korrektur (calculated, approved, sent) of the loaded quote; null = only As New.
  final SaveQuoteMode? inPlaceMode;

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Save quote'),
      content: SizedBox(
        width: 520,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.add_circle_outline),
              title: const Text('As New'),
              subtitle: const Text('Save under the next quote number for the current buyer/seller context.'),
              onTap: () => Navigator.of(context).pop(SaveQuoteMode.asNew),
            ),
            const Divider(height: 1),
            ListTile(
              enabled: inPlaceMode != null,
              leading: Icon(
                inPlaceMode == SaveQuoteMode.korrektur ? Icons.edit_note_outlined : Icons.save_as_outlined,
              ),
              title: Text(
                (inPlaceMode ?? (loadedQuote?.statusCode == 'draft' ? SaveQuoteMode.overwrite : SaveQuoteMode.korrektur))
                    .label,
              ),
              subtitle: Text(
                loadedQuote == null
                    ? 'Load an existing quote first.'
                    : inPlaceMode == SaveQuoteMode.overwrite
                        ? 'Save again as ${loadedQuote!.quoteNo}.'
                        : inPlaceMode == SaveQuoteMode.korrektur
                            ? 'Save as ${loadedQuote!.quoteNo} · Korrektur ${loadedQuote!.korrekturNo + 1}.'
                            : loadedQuote!.statusCode == 'draft'
                                ? 'Kommission or customer changed: save As New.'
                                : 'For calculated, approved or sent quotes, if the input changed and customer and Kommission stayed the same.',
              ),
              onTap: inPlaceMode == null ? null : () => Navigator.of(context).pop(inPlaceMode),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
      ],
    );
  }
}

void _addAttentionMessage(
  Map<String, List<String>> grouped,
  Iterable<String> stepKeys,
  String message,
) {
  final text = message.trim();
  if (text.isEmpty) return;
  for (final stepKey in stepKeys) {
    final messages = grouped.putIfAbsent(stepKey, () => <String>[]);
    if (!messages.contains(text)) messages.add(text);
  }
}

Map<String, dynamic> _attentionRecord(Object? value) {
  return value is Map ? Map<String, dynamic>.from(value) : const {};
}

String _staticBeamPositionLabel(String code) {
  return _staticBeamPositionOptions
      .where((option) => option.code == code)
      .map((option) => option.label)
      .firstOrNull ?? code;
}

const _staticBeamAssemblyArticles = {'15187', '15186', '6010', '6122'};
const _staticBeamAssemblyRoles = {
  'static_beam',
  'static_beam_cover',
  'static_end_cap',
  'static_end_cap_gasket',
};

String? _staticBeamAssemblyArticle(Iterable<Object?> values) {
  for (final value in values) {
    final normalized = '${value ?? ''}'.trim();
    for (final article in _staticBeamAssemblyArticles) {
      if (normalized == article || normalized.startsWith('$article ')) {
        return article;
      }
    }
  }
  return null;
}

String? _staticBeamAssemblyLineArticle(Map<String, dynamic> line) {
  final source = _attentionRecord(line['source']);
  return _staticBeamAssemblyArticle([
    line['profile_no'],
    line['article_no'],
    source['profile_no'],
    source['article_no'],
  ]);
}

bool _isStaticBeamAssemblyLine(Map<String, dynamic> line) {
  final source = _attentionRecord(line['source']);
  final article = _staticBeamAssemblyLineArticle(line);
  final role = '${line['role'] ?? source['component_role'] ?? ''}'.trim();
  return article != null || _staticBeamAssemblyRoles.contains(role);
}

bool _isManualOrChangedLine(Map<String, dynamic> line) {
  final source = _attentionRecord(line['source']);
  if ('${source['source_type'] ?? ''}'.trim().toLowerCase() == 'manual') {
    return true;
  }
  if (source['override_applied'] == true || source['overrideApplied'] == true) {
    return true;
  }
  final segments = line['segments'] is List ? line['segments'] as List : const [];
  return segments.whereType<Map>().any((raw) {
    final state = '${raw['override_state'] ?? raw['overrideState'] ?? ''}'
        .trim()
        .toLowerCase();
    return state == 'overridden' || state == 'excluded';
  });
}

String _attentionBomLineLabel(Map<String, dynamic> line) {
  final source = _attentionRecord(line['source']);
  final article = '${line['article_no'] ?? line['profile_no'] ?? ''}'.trim();
  final name = '${line['name'] ?? source['component_name'] ?? 'Component'}'.trim();
  final quantity = _num(line['quantity']);
  final unit = _formatUnitLabel('${line['unit_code'] ?? 'piece'}');
  final segments = line['segments'] is List ? line['segments'] as List : const [];
  final dimensions = segments.whereType<Map>().map((raw) {
    final segment = Map<String, dynamic>.from(raw);
    final count = _num(segment['quantity']);
    final length = _num(segment['length_mm']);
    return length > 1
        ? '${_formatLengthNumber(count)} × ${_formatLengthNumber(length)} mm'
        : null;
  }).whereType<String>().toSet().join(', ');
  final state = '${source['source_type'] ?? ''}'.trim().toLowerCase() == 'manual'
      ? 'manual'
      : (_isManualOrChangedLine(line) ? 'changed' : null);
  final identity = [article, name].where((part) => part.isNotEmpty).join(' · ');
  return '$identity: ${_formatLengthNumber(quantity)} $unit'
      '${dimensions.isEmpty ? '' : ' ($dimensions)'}'
      '${state == null ? '' : ' [$state]'}';
}

List<Map<String, dynamic>> _staticBeamAssemblyLines({
  CalculatorResult? result,
  CalculatorSetContentsPreview? preview,
}) {
  final sourceLines = <Map<String, dynamic>>[
    ...(result?.effectiveSetBom ?? preview?.effectiveBom ?? const []),
    ...(result?.manualBom ?? preview?.manualBom ?? const []),
    ...(result?.derivedAccessories ?? preview?.derivedAccessories ?? const []),
  ];
  final resultLines = <Map<String, dynamic>>[];
  final seen = <String>{};
  for (final line in sourceLines.where(_isStaticBeamAssemblyLine)) {
    final label = _attentionBomLineLabel(line);
    if (seen.add(label)) resultLines.add(line);
  }
  return resultLines;
}

bool _isStaticBeamAssemblySetContentItem(CalculatorSetContentItem item) {
  final article = _staticBeamAssemblyArticle({
    item.articleNo,
    item.profileNo,
    item.baseCode,
    item.variantSku,
  });
  final role = '${item.sourceComponent['component_role'] ?? ''}'.trim();
  return article != null || _staticBeamAssemblyRoles.contains(role);
}

bool _isManualOrChangedSetContentItem(CalculatorSetContentItem item) {
  return item.isManual ||
      item.isDerivedOverride ||
      !item.enabled ||
      item.overrideApplied ||
      item.isOverridden;
}

String _attentionSetContentItemLabel(CalculatorSetContentItem item) {
  final article = [
    item.articleNo,
    item.profileNo,
    item.baseCode,
  ].whereType<String>().map((value) => value.trim()).where((value) => value.isNotEmpty).firstOrNull ?? '';
  final name = item.name?.trim() ?? 'Component';
  final identity = [article, name].where((part) => part.isNotEmpty).join(' · ');
  final length = item.lengthMm != null && item.lengthMm! > 1
      ? ', ${_formatLengthNumber(item.lengthMm!)} mm'
      : '';
  final state = !item.enabled
      ? 'excluded'
      : (item.isManual ? 'manual' : 'changed');
  return '$identity: ${_formatLengthNumber(item.quantity)}'
      '${item.unitCode == null ? '' : ' ${_formatUnitLabel(item.unitCode!)}'}'
      '$length [$state]';
}

List<CalculatorSetContentItem> _staticBeamManualOrChangedSetContentItems(
  CalculatorDraft draft,
) {
  final items = <CalculatorSetContentItem>[];
  final seen = <String>{};
  for (final tab in draft.setContents) {
    for (final item in tab.items) {
      if (!_isStaticBeamAssemblySetContentItem(item) ||
          !_isManualOrChangedSetContentItem(item)) {
        continue;
      }
      final label = _attentionSetContentItemLabel(item);
      if (seen.add(label)) items.add(item);
    }
  }
  return items;
}

bool _isPaintHandling(String label, {String? itemTypeCode}) {
  final normalized = '$label ${itemTypeCode ?? ''}'.toLowerCase();
  return normalized.contains('lack') ||
      normalized.contains('paint') ||
      normalized.contains('coating') ||
      normalized.contains('pulver') ||
      normalized.contains('farbe') ||
      normalized.contains('colour');
}

Map<String, List<String>> _calculatorAttentionMessagesByStep({
  required CalculatorDraft draft,
  CalculatorResult? result,
  CalculatorSetContentsPreview? setContentsPreview,
  CalculatorTemplateOption? selectedTemplate,
  CalculatorContext? calculatorContext,
}) {
  final grouped = <String, List<String>>{};

  final relatedCustomerId = draft.relatedCustomerId?.trim() ?? '';
  if (relatedCustomerId.isNotEmpty) {
    final relation = calculatorContext?.relatedCustomers
        .where((entry) => entry.id == relatedCustomerId)
        .firstOrNull;
    final parent = calculatorContext?.organizations
        .where((entry) => entry.id == draft.organizationId)
        .firstOrNull;
    final parentName = parent?.label.trim() ?? '';
    final childName = relation?.label.trim() ?? relatedCustomerId;
    final relationLabel = parentName.isEmpty ? childName : '$parentName → $childName';
    _addAttentionMessage(
      grouped,
      const ['product', 'summary'],
      'B2B relation selected: $relationLabel. Separate B2B commercial pricing is active.',
    );
  }

  if (draft.addWallSealPressurePlate) {
    _addAttentionMessage(
      grouped,
      const ['set_contents'],
      'Anpressplatte für Wanddichtung (6179) is enabled.',
    );
  }
  if (draft.wallGutterBlendeLongLength) {
    _addAttentionMessage(
      grouped,
      const ['set_contents'],
      '16912 Langmaß is enabled; from 14000 mm verify manually.',
    );
  }
  if (calculatorContext != null) {
    final glassCutIds = {
      for (final definitions in calculatorContext.additionalHandlingByParentItemId.values)
        for (final definition in definitions)
          if (_isGlassCutHandling(definition)) definition.catalogItemId,
    };
    if (draft.options.any((option) =>
        option.additionalHandlings.any((handling) => glassCutIds.contains(handling.catalogItemId)))) {
      final handlingItemIds = calculatorContext.optionCatalogItems
          .where((item) => item.baseCode.trim() == _glassCutHandlingArticleNo)
          .map((item) => item.id)
          .toSet();
      final quantity = draft.options
          .where((option) => handlingItemIds.contains(option.catalogItemId))
          .fold<num>(0, (sum, option) => sum + option.quantity);
      _addAttentionMessage(
        grouped,
        const ['options', 'summary'],
        'Glaszuschnitt (GZO / SRGH): Anzahl "Handling 30 min" nach tatsächlichem Aufwand prüfen – aktuell ${_formatInputQuantity(quantity)} Stk.',
      );
    }
  }
  if (draft.isEinzelteile && draft.reclamation) {
    _addAttentionMessage(grouped, const ['template', 'summary'], 'Reklamation discount: 100%.');
  } else if (draft.additionalDiscountEnabled) {
    final discountPct = draft.additionalDiscountPct.toDouble();
    final discountReasonCode = draft.additionalDiscountReasonCode;
    final discountReason = (calculatorContext?.references['discount_types'] ?? const [])
        .where((option) => option.code == discountReasonCode)
        .map((option) => option.label)
        .firstOrNull;
    final pctLabel = discountPct.toStringAsFixed(
      discountPct == discountPct.roundToDouble() ? 0 : 1,
    );
    _addAttentionMessage(
      grouped,
      const ['summary'],
      'Additional discount: $pctLabel%${discountReason == null ? '' : ' · $discountReason'}.',
    );
  }

  if (draft.addStaticBeamAssembly) {
    const assemblySteps = ['model', 'set_contents', 'accessory'];
    final positionLabel = _staticBeamPositionLabel(
      draft.staticBeamPositionCode,
    );
    _addAttentionMessage(
      grouped,
      assemblySteps,
      'Statikträger assembly is enabled. Mounting type: $positionLabel.',
    );

    final assemblyLines = _staticBeamAssemblyLines(
      result: result,
      preview: setContentsPreview,
    );
    final changedLines = assemblyLines.where(_isManualOrChangedLine).toList();
    final changedSetContentItems =
        _staticBeamManualOrChangedSetContentItems(draft);
    if (changedLines.isNotEmpty || changedSetContentItems.isNotEmpty) {
      final labels = <String>{
        ...changedLines.map(_attentionBomLineLabel),
        ...changedSetContentItems.map(_attentionSetContentItemLabel),
      };
      _addAttentionMessage(
        grouped,
        assemblySteps,
        'Manual or changed Statikträger positions: '
        '${labels.join('; ')}.',
      );
    }

  }

  RoofGeometryCalculation? splitCalculation;
  final serverSplitCalculation = result == null
      ? null
      : roofGeometryCalculationFromSources(result.sources);
  if (serverSplitCalculation != null) {
    splitCalculation = serverSplitCalculation;
  } else if (selectedTemplate != null && calculatorContext != null) {
    final modelState = _roofModelStateFor(
      calculatorContext,
      draft,
      selectedTemplate,
    );
    final selectedModel = modelState.options
        .where((option) => option.code == draft.modelCode)
        .cast<CalculatorOption?>()
        .firstOrNull;
    splitCalculation = calculateRoofGeometryForDraft(
      draft: draft,
      template: selectedTemplate,
      model: selectedModel,
    );
  }
  if (splitCalculation != null) {
    final splitLabels = <String>[];
    for (final module in splitCalculation.modules) {
      final glassSplit = module.glassCutPositionsMm.isNotEmpty;
      final profileSplit = module.profileCutPositionsMm.isNotEmpty;
      if (!glassSplit && !profileSplit) continue;
      final tabIndex = module.moduleIndex - 1;
      final tab = tabIndex >= 0 && tabIndex < draft.setContents.length
          ? draft.setContents[tabIndex]
          : null;
      final manual = tab != null && (
          (glassSplit &&
              tab.manufacturingSplitMode('glass') == 'manual' &&
              tab.manufacturingSplitCuts('glass').isNotEmpty) ||
          (profileSplit &&
              tab.manufacturingSplitMode('profiles') == 'manual' &&
              tab.manufacturingSplitCuts('profiles').isNotEmpty));
      final kinds = <String>[
        if (glassSplit) 'glass',
        if (profileSplit) 'profile',
      ].join(' + ');
      splitLabels.add(
        '${_moduleDisplayLabel(module.role, module.moduleIndex)}: '
        '$kinds ${manual ? 'manual' : 'auto'} split',
      );
    }
    if (splitLabels.isNotEmpty) {
      _addAttentionMessage(
        grouped,
        const ['dimensions'],
        'Manufacturing split: ${splitLabels.join('; ')}.',
      );
    }
  }

  final deltaLines = result?.setDeltaBom ??
      setContentsPreview?.setDeltaBom ??
      const <Map<String, dynamic>>[];
  final priceSwitchLines = deltaLines.where(_isMissingSetPieceAbzugCase).toList();
  if (priceSwitchLines.isNotEmpty) {
    final enabled = <String>[];
    final disabled = <String>[];
    for (final line in priceSwitchLines) {
      final article = _bomArticleNo(line);
      final label = article.isEmpty ? '${line['name'] ?? 'Position'}' : article;
      (draft.missingSetPieceAbzugArticleNos.contains(article)
              ? enabled
              : disabled)
          .add(label);
    }
    if (enabled.isNotEmpty) {
      _addAttentionMessage(
        grouped,
        const ['set_contents'],
        'Current set delta price inclusion is ON for: ${enabled.toSet().join(', ')}.',
      );
    }
    if (disabled.isNotEmpty) {
      _addAttentionMessage(
        grouped,
        const ['set_contents'],
        'Current set delta price inclusion is OFF for: ${disabled.toSet().join(', ')}.',
      );
    }
  }

  final defaultMaxGlassWidth = selectedTemplate?.defaultMaxGlassFieldWidthMm;
  final maxGlassWidth = draft.maxGlassFieldWidthMm;
  if (defaultMaxGlassWidth != null &&
      maxGlassWidth != null &&
      maxGlassWidth != defaultMaxGlassWidth) {
    _addAttentionMessage(
      grouped,
      const ['covering'],
      'Max glass field width is $maxGlassWidth mm; template default is '
      '$defaultMaxGlassWidth mm.',
    );
  }

  final selectedColor = _normalizeRalCode(draft.colorCode);
  final standardColors = (calculatorContext?.references['colors'] ?? const [])
      .map((option) => _normalizeRalCode(option.code))
      .whereType<String>()
      .toSet();
  final isSpecialColor = selectedColor != null &&
      standardColors.isNotEmpty &&
      !standardColors.contains(selectedColor);
  if (isSpecialColor) {
    final specialColorLine = result?.visibleLines
        .where((line) => '${line['label'] ?? ''}'.toLowerCase().contains('sonderfarbe'))
        .firstOrNull;
    if (specialColorLine != null) {
      _addAttentionMessage(
        grouped,
        const ['color'],
        'Additional coating service: ${specialColorLine['label']}.',
      );
    }
  }

  final handlingLabels = <String>{};
  final paintHandlingLabels = <String>{};
  for (final line in result?.optionBom ?? const <Map<String, dynamic>>[]) {
    final source = _attentionRecord(line['source']);
    if ('${source['source_type'] ?? ''}'.trim() != 'additional_handling') {
      continue;
    }
    final label = '${line['name'] ?? line['article_no'] ?? 'Additional handling'}'.trim();
    handlingLabels.add(label);
    if (_isPaintHandling(label)) paintHandlingLabels.add(label);
  }
  if (handlingLabels.isEmpty && calculatorContext != null) {
    final itemsById = {
      for (final item in calculatorContext.optionCatalogItems) item.id: item,
    };
    for (final option in draft.options) {
      for (final handling in option.additionalHandlings) {
        final item = itemsById[handling.catalogItemId];
        final label = item == null
            ? handling.catalogItemId
            : [item.profileNo, item.baseCode, item.name]
                .whereType<String>()
                .where((value) => value.trim().isNotEmpty)
                .toSet()
                .join(' · ');
        handlingLabels.add(label);
        if (_isPaintHandling(label, itemTypeCode: item?.itemTypeCode)) {
          paintHandlingLabels.add(label);
        }
      }
    }
  }
  if (handlingLabels.isNotEmpty) {
    _addAttentionMessage(
      grouped,
      const ['options'],
      'Additional processing services: ${handlingLabels.join('; ')}.',
    );
  }
  if (paintHandlingLabels.isNotEmpty) {
    _addAttentionMessage(
      grouped,
      const ['color'],
      'Additional painting services: ${paintHandlingLabels.join('; ')}.',
    );
  }

  return grouped;
}

/// Article numbers of the geometry-driving components that carry a manual
/// override or exclusion in the current draft.
List<String> _manualGeometryOverrideArticles(CalculatorDraft draft) {
  final articles = <String>{};
  for (final tab in draft.setContents) {
    for (final item in tab.items) {
      if (!item.isCalculated || !item.isOverridden) continue;
      for (final articleNo in _moduleEditorArticleNames.keys) {
        if (_moduleEditorItemMatchesArticle(item, articleNo)) {
          articles.add(articleNo);
        }
      }
    }
  }
  return articles.toList()..sort();
}

void _addWarningMessage(
  Map<String, List<String>> grouped,
  String stepKey,
  Object? message,
) {
  final text = message?.toString().trim() ?? '';
  if (text.isEmpty) return;
  final messages = grouped.putIfAbsent(stepKey, () => <String>[]);
  if (!messages.contains(text)) messages.add(text);
}

String _warningStepKey(Map<String, dynamic> warning) {
  final explicitStep = '${warning['step_key'] ?? warning['step'] ?? ''}'
      .trim()
      .toLowerCase()
      .replaceAll(RegExp(r'[\s-]+'), '_');
  if (_steps.any((step) => step.key == explicitStep)) return explicitStep;

  final code = '${warning['code'] ?? ''}'.trim().toLowerCase();
  if (code.startsWith('option_') ||
      code.startsWith('additional_handling_')) {
    return 'options';
  }
  if (code.startsWith('glass_') || code.contains('covering')) {
    return 'covering';
  }
  if (code.startsWith('special_color_') || code.contains('colour')) {
    return 'color';
  }
  if (code.contains('derived_accessor')) return 'accessory';
  if (code.contains('set_') ||
      code.contains('abzug') ||
      code.contains('manual_component')) {
    return 'set_contents';
  }
  if (code.startsWith('roof_') ||
      code.contains('matrix') ||
      code.contains('dimension') ||
      code.contains('profile_length')) {
    return 'dimensions';
  }
  return 'summary';
}

bool _isAbzugWarningRecord(Map<String, dynamic> warning) {
  final code = '${warning['code'] ?? ''}'.trim().toLowerCase();
  final message = '${warning['message'] ?? ''}'.trim().toLowerCase();
  return code.contains('abzug') || message.contains('abzug');
}

bool _isAbzugDiagnosticRecord(Map<String, dynamic> row) {
  final optionCode = '${row['option_code'] ?? ''}'.trim().toUpperCase();
  final warning = '${row['warning'] ?? ''}'.trim().toLowerCase();
  return optionCode.startsWith('ABZUG:') || warning.contains('abzug');
}

String? _combinedAbzugWarningMessage({
  required CalculatorDraft draft,
  CalculatorResult? result,
  CalculatorSetContentsPreview? setContentsPreview,
  Iterable<Map<String, dynamic>> warningRecords = const [],
}) {
  final deltaLines = result?.setDeltaBom ??
      setContentsPreview?.setDeltaBom ??
      const <Map<String, dynamic>>[];
  final setQuantityLines = deltaLines
      .where(_isMissingSetPieceAbzugCase)
      .toList(growable: false);
  final parts = <String>[];

  if (setQuantityLines.isNotEmpty) {
    final articles = setQuantityLines
        .map(_bomArticleNo)
        .where((article) => article.isNotEmpty)
        .toSet()
        .toList(growable: false);
    final includedCount = setQuantityLines.where((line) {
      final article = _bomArticleNo(line);
      return article.isNotEmpty &&
          draft.missingSetPieceAbzugArticleNos.contains(article);
    }).length;
    final state = includedCount == 0
        ? 'excluded from pricing'
        : includedCount == setQuantityLines.length
            ? 'included in pricing'
            : 'only partially included in pricing';
    parts.add(
      articles.isEmpty
          ? 'set-quantity Abzug is $state'
          : 'set-quantity Abzug for ${articles.join(', ')} is $state',
    );
  }

  final missingPriceLabels = <String>{};
  for (final row in result?.setDeltaDiagnostics ??
      const <Map<String, dynamic>>[]) {
    if (!_isAbzugDiagnosticRecord(row) || row['price_found'] != false) {
      continue;
    }
    final optionCode = '${row['option_code'] ?? ''}'.trim();
    final article = '${row['article_no'] ?? row['profile_no'] ?? ''}'.trim();
    final targetArticle = article.isNotEmpty
        ? article
        : optionCode.toUpperCase().startsWith('ABZUG:')
            ? optionCode.substring('ABZUG:'.length).trim()
            : '';
    final name = '${row['name'] ?? ''}'.trim();
    final label = targetArticle.isNotEmpty
        ? targetArticle
        : name.isNotEmpty
            ? name
            : optionCode;
    if (label.isNotEmpty) missingPriceLabels.add(label);
  }
  if (missingPriceLabels.isNotEmpty) {
    parts.add(
      'no Abzug price is configured for ${missingPriceLabels.join(', ')}',
    );
  }

  final hasRawAbzugWarning = warningRecords.any(_isAbzugWarningRecord);
  if (parts.isEmpty && !hasRawAbzugWarning) return null;
  if (parts.isEmpty) parts.add('the Abzug configuration requires review');

  return 'Abzug requires review: ${parts.join('; ')}. '
      'Review Set contents > Current set delta.';
}

Map<String, List<String>> _calculatorWarningMessagesByStep({
  required CalculatorDraft draft,
  CalculatorResult? result,
  CalculatorSetContentsPreview? setContentsPreview,
  Iterable<Map<String, dynamic>> catalogWarnings = const [],
  Iterable<String> standardColorCodes = const [],
}) {
  final grouped = <String, List<String>>{};
  final previewWarnings =
      setContentsPreview?.warnings ?? const <Map<String, dynamic>>[];
  final resultWarnings = result?.warnings ?? const <Map<String, dynamic>>[];
  final allWarningRecords = <Map<String, dynamic>>[
    ...catalogWarnings,
    ...previewWarnings,
    ...resultWarnings,
  ];

  bool isManufacturingSplitWarning(Map<String, dynamic> warning) =>
      '${warning['code'] ?? ''}'.trim().toLowerCase() ==
      'manufacturing_split_reinforcement_required';
  final manufacturingSplitMessages = allWarningRecords
      .where(isManufacturingSplitWarning)
      .map((warning) => '${warning['message'] ?? ''}'.trim())
      .where((message) => message.isNotEmpty)
      .toSet();

  for (final message in _moduleDimensionWarningMessages(draft)) {
    _addWarningMessage(grouped, 'dimensions', message);
  }

  // Höhe UKR (Unterkante Rinne) is the top of the posts: above the post length of the set the posts are too short.
  final postSetLength = geometryPreviewPostSetLengthMm(draft.setContents);
  final frontHeight = draft.roofFrontHeightMm;
  if (postSetLength != null && frontHeight != null && frontHeight > postSetLength) {
    final message = 'Höhe UKR $frontHeight mm exceeds the post length in the set (${postSetLength.round()} mm). '
        'Plan longer posts in Set contents.';
    for (final stepKey in const ['dimensions', 'set_contents']) {
      _addWarningMessage(grouped, stepKey, message);
    }
  }

  final manualGeometryArticles = _manualGeometryOverrideArticles(draft);
  if (manualGeometryArticles.isNotEmpty) {
    final manualGeometryMessage =
        'Roof geometry was recalculated from manual Set contents values for '
        '${manualGeometryArticles.join(', ')}. Glass fields and the dependent '
        'components follow these values instead of the automatic layout.';
    for (final stepKey in const ['set_contents', 'dimensions', 'covering']) {
      _addWarningMessage(grouped, stepKey, manualGeometryMessage);
    }
  }

  final selectedColor = _normalizeRalCode(draft.colorCode);
  final normalizedStandardColors = standardColorCodes
      .map(_normalizeRalCode)
      .whereType<String>()
      .toSet();
  if (selectedColor != null &&
      normalizedStandardColors.isNotEmpty &&
      !normalizedStandardColors.contains(selectedColor) &&
      (draft.productionColorCode?.trim().isEmpty ?? true)) {
    _addWarningMessage(
      grouped,
      'color',
      'Production color code is required for the selected non-standard color.',
    );
  }

  for (final warning in catalogWarnings) {
    if (_isAbzugWarningRecord(warning) ||
        isManufacturingSplitWarning(warning)) {
      continue;
    }
    _addWarningMessage(
      grouped,
      _warningStepKey(warning),
      warning['message'] ?? warning['code'],
    );
  }

  for (final warning in previewWarnings) {
    if (_isAbzugWarningRecord(warning) ||
        isManufacturingSplitWarning(warning)) {
      continue;
    }
    _addWarningMessage(
      grouped,
      _warningStepKey(warning),
      warning['message'] ?? warning['code'],
    );
  }

  if (manufacturingSplitMessages.isNotEmpty) {
    _addWarningMessage(
      grouped,
      'set_contents',
      manufacturingSplitMessages.length == 1
          ? manufacturingSplitMessages.first
          : 'Manufacturing split is configured for multiple roof segments. Manually add the required reinforcement/support components at the segment joints in Set Contents (for example Statikträger, cover or posts as required by the construction).',
    );
  }

  if (result == null) {
    final abzugMessage = _combinedAbzugWarningMessage(
      draft: draft,
      setContentsPreview: setContentsPreview,
      warningRecords: allWarningRecords,
    );
    if (abzugMessage != null) {
      _addWarningMessage(grouped, 'set_contents', abzugMessage);
    }
    return grouped;
  }

  for (final warning in resultWarnings) {
    final code = '${warning['code'] ?? ''}'.trim().toLowerCase();
    // Option warnings are routed more accurately through their existing
    // per-section diagnostics below.
    if (code.startsWith('option_') ||
        _isAbzugWarningRecord(warning) ||
        isManufacturingSplitWarning(warning)) {
      continue;
    }
    _addWarningMessage(
      grouped,
      _warningStepKey(warning),
      warning['message'] ?? warning['code'],
    );
  }

  void addDiagnosticWarnings(
    String stepKey,
    List<Map<String, dynamic>> diagnostics, {
    bool skipAbzug = false,
  }) {
    for (final row in diagnostics) {
      if (skipAbzug && _isAbzugDiagnosticRecord(row)) continue;
      if (row['set_netted'] == true) continue;
      final warning = '${row['warning'] ?? ''}'.trim();
      if (warning.isNotEmpty) {
        _addWarningMessage(grouped, stepKey, warning);
      } else if (row['price_found'] == false) {
        final label =
            '${row['name'] ?? row['article_no'] ?? row['option_code'] ?? 'Position'}'
                .trim();
        _addWarningMessage(
          grouped,
          stepKey,
          '$label has no configured price.',
        );
      }
    }
  }

  addDiagnosticWarnings(
    'set_contents',
    result.setDeltaDiagnostics,
    skipAbzug: true,
  );
  addDiagnosticWarnings(
    'set_contents',
    result.manualComponentDiagnostics,
  );
  addDiagnosticWarnings(
    'accessory',
    result.derivedAccessoryDiagnostics,
  );
  addDiagnosticWarnings(
    'options',
    result.optionDiagnostics,
  );

  final abzugMessage = _combinedAbzugWarningMessage(
    draft: draft,
    result: result,
    setContentsPreview: setContentsPreview,
    warningRecords: allWarningRecords,
  );
  if (abzugMessage != null) {
    _addWarningMessage(grouped, 'set_contents', abzugMessage);
  }

  final missingWeightItems =
      (result.weights['missing_weight_items'] as List? ?? const [])
          .map((item) => '$item'.trim())
          .where((item) => item.isNotEmpty)
          .toList(growable: false);
  if (missingWeightItems.isNotEmpty) {
    _addWarningMessage(
      grouped,
      'summary',
      'Weight is partial. Missing catalog weight data: ${missingWeightItems.join(', ')}',
    );
  }

  return grouped;
}

List<String> _flattenWarningMessages(
  Map<String, List<String>> grouped,
) {
  final messages = <String>[];
  final seen = <String>{};

  void addStep(String stepKey) {
    for (final message in grouped[stepKey] ?? const []) {
      if (seen.add(message)) messages.add(message);
    }
  }

  for (final step in _steps) {
    addStep(step.key);
  }
  for (final stepKey in grouped.keys) {
    if (!_steps.any((step) => step.key == stepKey)) addStep(stepKey);
  }
  return messages;
}

class _PriceHeader extends ConsumerStatefulWidget {
  const _PriceHeader({
    required this.result,
    required this.draft,
    required this.selectedTemplate,
    required this.calculatorContext,
    required this.needsRecalculation,
    required this.quoteId,
    required this.quoteStatusCode,
    required this.canSubmit,
    required this.repository,
    required this.onQuoteSubmitted,
    required this.onQuoteStatusChanged,
  });

  final CalculatorResult result;
  final CalculatorDraft draft;
  final CalculatorTemplateOption? selectedTemplate;
  final CalculatorContext calculatorContext;
  final bool needsRecalculation;
  final String? quoteId;
  final String quoteStatusCode;
  final bool canSubmit;
  final CalculatorRepository repository;
  final Future<void> Function(QuoteSubmitResult result) onQuoteSubmitted;
  final Future<void> Function(QuoteStatusChangeResult result)
      onQuoteStatusChanged;

  @override
  ConsumerState<_PriceHeader> createState() => _PriceHeaderState();
}

class _PriceHeaderState extends ConsumerState<_PriceHeader> {
  bool _showB2bPrice = false;

  CalculatorResult get result => widget.result;
  CalculatorDraft get draft => widget.draft;
  CalculatorTemplateOption? get selectedTemplate => widget.selectedTemplate;
  CalculatorContext get calculatorContext => widget.calculatorContext;
  bool get needsRecalculation => widget.needsRecalculation;
  String? get quoteId => widget.quoteId;
  String get quoteStatusCode => widget.quoteStatusCode;
  bool get canSubmit => widget.canSubmit;
  CalculatorRepository get repository => widget.repository;
  Future<void> Function(QuoteSubmitResult result) get onQuoteSubmitted =>
      widget.onQuoteSubmitted;
  Future<void> Function(QuoteStatusChangeResult result) get onQuoteStatusChanged =>
      widget.onQuoteStatusChanged;

  @override
  void didUpdateWidget(covariant _PriceHeader oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.result.hasB2bCommercialView && _showB2bPrice) {
      _showB2bPrice = false;
    }
  }

  List<String> _discountsFor(
    Map<String, dynamic> price, {
    bool includeDiagnostics = false,
  }) {
    final labels = <String>[];
    final seen = <String>{};
    final breakdown = price['discount_breakdown'];
    if (breakdown is List) {
      for (final raw in breakdown.whereType<Map>()) {
        final row = Map<String, dynamic>.from(raw);
        final pct = _num(row['discount_pct']).toDouble();
        if (pct <= 0) continue;
        final source = '${row['label'] ?? row['code'] ?? 'Discount'}'.trim();
        final label =
            '$source ${pct.toStringAsFixed(pct == pct.roundToDouble() ? 0 : 1)}%';
        if (seen.add(label)) labels.add(label);
      }
    }

    if (includeDiagnostics) {
      final diagnostics = [
        ...result.setDeltaDiagnostics,
        ...result.derivedAccessoryDiagnostics,
        ...result.manualComponentDiagnostics,
        ...result.optionDiagnostics,
      ];
      for (final row in diagnostics) {
        final pct = _num(row['item_discount_pct']).toDouble();
        if (pct <= 0) continue;
        final source =
            '${row['option_price_list_code'] ?? row['price_list_code'] ?? 'Position'}'
                .trim();
        final label =
            '$source ${pct.toStringAsFixed(pct == pct.roundToDouble() ? 0 : 1)}%';
        if (seen.add(label)) labels.add(label);
      }
    }

    if (labels.isEmpty) {
      final global = _num(price['discount_pct']).toDouble();
      if (global > 0) {
        final label =
            'Organization ${global.toStringAsFixed(global == global.roundToDouble() ? 0 : 1)}%';
        if (seen.add(label)) labels.add(label);
      }
    }
    return labels;
  }

  String _discountText(List<String> discounts) {
    if (discounts.isEmpty) return 'Discounts: —';
    return [
      for (var index = 0; index < discounts.length; index++)
        '${index == 0 ? 'Discount 1' : 'then ${index + 1}'}: ${discounts[index]}',
    ].join(' · ');
  }

  String _organizationLabel(String? organizationId) {
    final id = organizationId?.trim() ?? '';
    if (id.isEmpty) return '—';
    final organization = calculatorContext.organizations
        .where((entry) => entry.id == id)
        .firstOrNull;
    if (organization != null) return _calculatorPartyShortCustomerLabel(organization);

    final related = calculatorContext.relatedCustomers.where((entry) {
      final raw = entry.raw;
      return [
        raw['child_organization_id'],
        raw['organization_id'],
        raw['branding_organization_id'],
      ].any((value) => '${value ?? ''}'.trim() == id);
    }).firstOrNull;
    if (related != null) return _calculatorPartyShortCustomerLabel(related);
    return id;
  }

  @override
  Widget build(BuildContext context) {
    final net = _num(result.price['net']);
    final gross = _num(result.price['gross']);
    final relationSelected = (draft.relatedCustomerId?.trim() ?? '').isNotEmpty;
    final hasB2b = relationSelected && result.hasB2bCommercialView;
    final b2bNet = _num(result.b2bPrice['net']);
    final b2bGross = _num(result.b2bPrice['gross']);
    final dealerViewRaw = result.commercialViews['dealer'];
    final dealerView = dealerViewRaw is Map
        ? Map<String, dynamic>.from(dealerViewRaw)
        : const <String, dynamic>{};
    final b2bView = result.b2bCommercialView;
    final dealerName = _organizationLabel(
      '${dealerView['buyerOrganizationId'] ?? dealerView['buyer_organization_id'] ?? draft.organizationId ?? ''}',
    );
    final b2bPartnerName = _organizationLabel(
      '${b2bView['buyerOrganizationId'] ?? b2bView['buyer_organization_id'] ?? ''}',
    );
    final margin = result.internalPrice['margin'];
    final discounts = _discountsFor(result.price, includeDiagnostics: true);
    final b2bDiscounts = _discountsFor(result.b2bPrice);
    final nonGlassComplete = _weightComplete(result.weights, 'set_complete')
        && _weightComplete(result.weights, 'accessories_complete')
        && _weightComplete(result.weights, 'options_complete');
    final nonGlassWeight = _weightValue(result.weights, 'set_kg')
        + _weightValue(result.weights, 'accessories_kg')
        + _weightValue(result.weights, 'options_kg');
    final warningMessagesByStep = _calculatorWarningMessagesByStep(
      draft: draft,
      result: result,
    );
    final attentionMessagesByStep = _calculatorAttentionMessagesByStep(
      draft: draft,
      result: result,
      selectedTemplate: selectedTemplate,
      calculatorContext: calculatorContext,
    );
    final warningMessages = _flattenWarningMessages(warningMessagesByStep);
    final attentionMessages = _flattenWarningMessages(attentionMessagesByStep);
    final warningGroups = _calculatorMessageGroupsByStep(warningMessagesByStep);
    final attentionGroups = _calculatorMessageGroupsByStep(attentionMessagesByStep);
    final notifier = ref.read(calculatorDraftProvider.notifier);
    final discountTypes = calculatorContext.references['discount_types'] ?? const [];
    final selectedDiscountReason = discountTypes
            .any((option) => option.code == draft.additionalDiscountReasonCode)
        ? draft.additionalDiscountReasonCode
        : null;
    final reclamation = draft.isEinzelteile && draft.reclamation;
    final additionalDiscountPct = reclamation ? 100.0 : draft.additionalDiscountPct.toDouble();
    final additionalDiscountPctText = additionalDiscountPct.toStringAsFixed(
      additionalDiscountPct == additionalDiscountPct.roundToDouble() ? 0 : 1,
    );
    final effectiveQuoteId = quoteId?.trim() ?? '';
    final loadedQuote = ref.watch(loadedQuoteProvider);
    final orderTypes = ref.watch(adminLookupProvider(quoteOrderTypeLookup)).asData?.value ?? const <Map<String, dynamic>>[];
    final orderTypeCode = loadedQuote?.id == effectiveQuoteId
        ? loadedQuote?.orderTypeCode ?? ''
        : orderTypes.where((row) => row['is_default'] == true).firstOrNull?['code']?.toString() ?? '';
    final orderTypeLabel = orderTypes.where((row) => row['code'] == orderTypeCode)
        .firstOrNull?['label']?.toString() ?? (orderTypeCode.isEmpty ? '—' : orderTypeCode);
    final korrekturNo = loadedQuote?.id == effectiveQuoteId ? loadedQuote?.korrekturNo ?? 0 : 0;

    Widget messageSlot({
      required bool attention,
      required List<String> messages,
      required List<CalculatorMessageGroup> groups,
    }) {
      if (messages.isEmpty) {
        return _ResultMessageCountPlate(
          attention: attention,
          count: 0,
        );
      }
      return SizedBox(
        width: 136,
        height: 36,
        child: attention
            ? _AttentionDropdown(
                messages: messages,
                groups: groups,
                width: 136,
              )
            : _WarningsDropdown(
                messages: messages,
                groups: groups,
                width: 136,
              ),
      );
    }

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 6,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  if (korrekturNo > 0)
                    Chip(
                      visualDensity: VisualDensity.compact,
                      label: Text('Korrektur $korrekturNo',
                        style: TextStyle(color: Theme.of(context).colorScheme.primary, fontWeight: FontWeight.w700)),
                    ),
                  Chip(
                    visualDensity: VisualDensity.compact,
                    label: Text(orderTypeLabel, softWrap: true),
                  ),
                  Chip(
                    visualDensity: VisualDensity.compact,
                    avatar: Icon(
                      needsRecalculation
                          ? Icons.error_outline
                          : result.status == 'valid'
                              ? Icons.check_circle
                              : Icons.warning_amber_rounded,
                      color: needsRecalculation
                          ? Theme.of(context).colorScheme.error
                          : null,
                    ),
                    label: Text(
                      needsRecalculation ? 'recalculate' : result.status,
                    ),
                    backgroundColor: needsRecalculation
                        ? Theme.of(context).colorScheme.errorContainer
                        : null,
                  ),
                  Tooltip(
                    message: dealerName,
                    child: Text(dealerName, maxLines: 1, overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
                  ),
                ],
              ),
              if (relationSelected)
                const Padding(
                  padding: EdgeInsets.only(top: 4),
                  child: Chip(visualDensity: VisualDensity.compact, label: Text('b2b')),
                ),
              if (hasB2b) Align(
                alignment: Alignment.centerLeft,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Transform.scale(
                      scale: 0.82,
                      alignment: Alignment.centerLeft,
                      child: Switch(
                        value: _showB2bPrice,
                        onChanged: (value) =>
                            setState(() => _showB2bPrice = value),
                      ),
                    ),
                    const SizedBox(width: 2),
                    Text(
                      'B2B price',
                      style: Theme.of(context).textTheme.labelMedium,
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 8),
              SelectionArea(
                child: Text.rich(
                  TextSpan(
                    children: [
                      TextSpan(
                        text: hasB2b
                            ? 'Base net / gross price: '
                            : 'Net / gross price: ',
                        style: Theme.of(context).textTheme.labelLarge,
                      ),
                      TextSpan(
                        text:
                            '${_moneyFormat.format(net)} / ${_moneyFormat.format(gross)}',
                        style: needsRecalculation
                            ? Theme.of(context)
                                .textTheme
                                .headlineSmall
                                ?.copyWith(
                                  color: Theme.of(context).colorScheme.error,
                                )
                            : Theme.of(context).textTheme.headlineSmall,
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 4),
              Text(
                _discountText(discounts),
                style: Theme.of(context).textTheme.labelLarge,
              ),
              if (hasB2b && _showB2bPrice) ...[
                const SizedBox(height: 12),
                Divider(
                  height: 1,
                  color: Theme.of(context).colorScheme.outlineVariant,
                ),
                const SizedBox(height: 10),
                SelectionArea(
                  child: Text(
                    b2bPartnerName,
                    style: Theme.of(context).textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                  ),
                ),
                const SizedBox(height: 3),
                SelectionArea(
                  child: Text.rich(
                    TextSpan(
                      children: [
                        TextSpan(
                          text: 'B2B net / gross price: ',
                          style: Theme.of(context).textTheme.labelLarge,
                        ),
                        TextSpan(
                          text:
                              '${_moneyFormat.format(b2bNet)} / ${_moneyFormat.format(b2bGross)}',
                          style: needsRecalculation
                              ? Theme.of(context)
                                  .textTheme
                                  .titleLarge
                                  ?.copyWith(
                                    color: Theme.of(context).colorScheme.error,
                                  )
                              : Theme.of(context).textTheme.titleLarge,
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  _discountText(b2bDiscounts),
                  style: Theme.of(context).textTheme.labelLarge,
                ),
              ],
              if (margin != null) ...[
                const SizedBox(height: 8),
                _MetricChip(
                  label: 'Margin',
                  value: _moneyFormat.format(_num(margin)),
                ),
              ],
              if (result.weights.isNotEmpty) ...[
                const SizedBox(height: 8),
                Text(
                  'Gewicht: Set ${nonGlassWeight > 0 ? '${nonGlassWeight.toStringAsFixed(1)} kg${nonGlassComplete ? '' : '*'}' : '—'} / '
                  'Markise: ${_weightText(result.weights, 'markise_kg', 'markise_complete')} / '
                  'Glas: ${_weightText(result.weights, 'glass_kg', 'glass_complete')} / '
                  'Gesamt: ${_weightText(result.weights, 'total_kg', 'total_complete')}',
                  style: Theme.of(context).textTheme.labelMedium,
                ),
              ],
              if (reclamation || calculatorContext.additionalDiscountAvailable) ...[
                const SizedBox(height: 10),
                Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 10,
                  runSpacing: 8,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Transform.scale(
                          scale: 0.82,
                          alignment: Alignment.centerLeft,
                          child: Switch(
                            value: reclamation || draft.additionalDiscountEnabled,
                            onChanged: reclamation ? null : notifier.setAdditionalDiscountEnabled,
                          ),
                        ),
                        const SizedBox(width: 2),
                        Text(
                          reclamation ? 'Reklamation discount' : 'Additional discount',
                          style: Theme.of(context).textTheme.labelMedium,
                        ),
                      ],
                    ),
                    if (reclamation || draft.additionalDiscountEnabled) ...[
                      SizedBox(
                        width: 92,
                        child: TextFormField(
                          key: ValueKey('additional-discount-$reclamation'),
                          enabled: !reclamation,
                          initialValue: additionalDiscountPctText,
                          keyboardType:
                              const TextInputType.numberWithOptions(decimal: true),
                          decoration: const InputDecoration(
                            labelText: 'Discount',
                            suffixText: '%',
                            isDense: true,
                          ),
                          onChanged: notifier.setAdditionalDiscountPct,
                        ),
                      ),
                      if (!reclamation) SizedBox(
                        width: 230,
                        child: DropdownButtonFormField<String>(
                          initialValue: selectedDiscountReason,
                          isExpanded: true,
                          decoration: const InputDecoration(
                            labelText: 'Reason',
                            isDense: true,
                          ),
                          items: [
                            for (final option in discountTypes)
                              DropdownMenuItem<String>(
                                value: option.code,
                                child: Text(option.label),
                              ),
                          ],
                          onChanged: notifier.setAdditionalDiscountReasonCode,
                        ),
                      ),
                    ],
                  ],
                ),
              ],
            ],
          ),
        ),
        const SizedBox(width: 16),
        SizedBox(
          width: 136,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              QuoteStatusButton(
                quoteId: effectiveQuoteId,
                statusCode: quoteStatusCode,
                repository: repository,
                prominent: true,
                onCompleted: onQuoteStatusChanged,
              ),
              const SizedBox(height: 8),
              QuoteSubmitButton(
                quoteId: effectiveQuoteId,
                statusCode: quoteStatusCode,
                repository: repository,
                enabled: effectiveQuoteId.isNotEmpty && canSubmit,
                prominent: true,
                onCompleted: onQuoteSubmitted,
              ),
              const SizedBox(height: 8),
              messageSlot(
                attention: true,
                messages: attentionMessages,
                groups: attentionGroups,
              ),
              const SizedBox(height: 8),
              messageSlot(
                attention: false,
                messages: warningMessages,
                groups: warningGroups,
              ),
            ],
          ),
        ),
      ],
    );
  }
}


class _ResultMessageCountPlate extends StatelessWidget {
  const _ResultMessageCountPlate({
    required this.attention,
    required this.count,
  });

  final bool attention;
  final int count;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final accentColor =
        attention ? colorScheme.onSurfaceVariant : colorScheme.error;
    final foregroundColor =
        attention ? colorScheme.onSurfaceVariant : colorScheme.onErrorContainer;
    final backgroundColor = attention
        ? colorScheme.surfaceContainerHighest.withValues(alpha: 0.72)
        : colorScheme.errorContainer.withValues(alpha: 0.55);
    final borderColor = attention
        ? colorScheme.outline.withValues(alpha: 0.5)
        : colorScheme.error.withValues(alpha: 0.5);

    return SizedBox(
      width: 136,
      height: 36,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: backgroundColor,
          border: Border.all(color: borderColor),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 9),
          child: Row(
            children: [
              Icon(
                attention
                    ? Icons.info_outline_rounded
                    : Icons.warning_amber_rounded,
                size: 17,
                color: accentColor,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  '${attention ? 'Attention' : 'Warnings'}: $count',
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.labelMedium?.copyWith(
                        color: foregroundColor,
                        fontWeight: FontWeight.w600,
                      ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}


class _AttentionDropdown extends StatelessWidget {
  const _AttentionDropdown({
    required this.messages,
    this.groups = const [],
    this.width,
  });

  final List<String> messages;
  final List<CalculatorMessageGroup> groups;
  final double? width;

  @override
  Widget build(BuildContext context) => CalculatorMessagesDropdown(
        groups: groups.isEmpty
            ? [CalculatorMessageGroup(label: '', messages: messages)]
            : groups,
        attention: true,
        width: width,
      );
}

class _WarningsDropdown extends StatelessWidget {
  const _WarningsDropdown({
    required this.messages,
    this.groups = const [],
    this.width,
  });

  final List<String> messages;
  final List<CalculatorMessageGroup> groups;
  final double? width;

  @override
  Widget build(BuildContext context) => CalculatorMessagesDropdown(
        groups: groups.isEmpty
            ? [CalculatorMessageGroup(label: '', messages: messages)]
            : groups,
        width: width,
      );
}

List<CalculatorMessageGroup> _calculatorMessageGroupsByStep(
  Map<String, List<String>> grouped,
) {
  final result = <CalculatorMessageGroup>[];
  final seen = <String>{};

  void addStep(String stepKey) {
    final messages = grouped[stepKey] ?? const <String>[];
    final uniqueMessages = <String>[];
    for (final message in messages) {
      if (seen.add(message)) uniqueMessages.add(message);
    }
    if (uniqueMessages.isEmpty) return;
    final step = _steps.where((entry) => entry.key == stepKey).firstOrNull;
    result.add(
      CalculatorMessageGroup(
        label: step?.title ?? stepKey,
        messages: uniqueMessages,
      ),
    );
  }

  for (final step in _steps) {
    addStep(step.key);
  }
  for (final stepKey in grouped.keys) {
    if (!_steps.any((step) => step.key == stepKey)) addStep(stepKey);
  }
  return result;
}


class _LinesTab extends StatelessWidget {
  const _LinesTab({required this.result, this.lines});

  final CalculatorResult result;
  final List<Map<String, dynamic>>? lines;

  @override
  Widget build(BuildContext context) {
    final visibleLines = lines ?? result.visibleLines;
    if (visibleLines.isEmpty) return const Center(child: Text('No lines.'));

    final sectionTitles = <String, String>{
      'base_set': 'Base set price',
      'set_delta': 'Set delta / Abzug',
      'derived_accessories': 'Derived accessories',
      'manual_components': 'Manual components',
      'glass': 'Eindeckung',
      'additional_articles': 'Zusätzliche Artikel',
      'special_color': 'Sonderfarbe',
      'options': 'Options / additional handling',
    };
    final hasSections = visibleLines.any((line) => '${line['section'] ?? ''}'.trim().isNotEmpty);
    if (hasSections) {
      final grouped = <String, List<Map<String, dynamic>>>{};
      for (final line in visibleLines) {
        final section = '${line['section'] ?? 'options'}'.trim();
        grouped.putIfAbsent(section.isEmpty ? 'options' : section, () => []).add(line);
      }
      final orderedSections = <String>[
        ...sectionTitles.keys.where(grouped.containsKey),
        ...grouped.keys.where((section) => !sectionTitles.containsKey(section)),
      ];
      return ListView(
        padding: const EdgeInsets.all(12),
        children: [
          for (final section in orderedSections)
            if (section == 'special_color')
              _CollapsibleLinesSection(
                title: sectionTitles[section] ?? section,
                lines: grouped[section]!,
                total: _sectionNetTotal(grouped[section]!),
              )
            else ...[
              _sectionHeader(
                context,
                sectionTitles[section] ?? section,
                '${grouped[section]!.length} line(s)',
              ),
              ..._lineTiles(context, grouped[section]!),
            ],
        ],
      );
    }

    final baseLines = visibleLines.take(1).toList(growable: false);
    var remaining = visibleLines.skip(baseLines.length).toList(growable: false);
    int pricedCount(List<Map<String, dynamic>> diagnostics) =>
        diagnostics.where((entry) => entry['price_found'] == true).length;
    List<Map<String, dynamic>> takeSection(int count) {
      final section = remaining.take(count).toList(growable: false);
      remaining = remaining.skip(section.length).toList(growable: false);
      return section;
    }

    final deltaLines = takeSection(pricedCount(result.setDeltaDiagnostics));
    final derivedLines = takeSection(pricedCount(result.derivedAccessoryDiagnostics));
    final manualLines = takeSection(pricedCount(result.manualComponentDiagnostics));
    final optionLines = remaining;

    return ListView(
      padding: const EdgeInsets.all(12),
      children: [
        if (baseLines.isNotEmpty) ...[
          _sectionHeader(context, 'Base set price'),
          ..._lineTiles(context, baseLines),
        ],
        if (deltaLines.isNotEmpty) ...[
          _sectionHeader(context, 'Set delta / Abzug', '${deltaLines.length} priced line(s)'),
          ..._lineTiles(context, deltaLines),
        ],
        if (derivedLines.isNotEmpty) ...[
          _sectionHeader(context, 'Derived accessories', '${derivedLines.length} priced line(s)'),
          ..._lineTiles(context, derivedLines),
        ],
        if (manualLines.isNotEmpty) ...[
          _sectionHeader(context, 'Manual components', '${manualLines.length} priced line(s)'),
          ..._lineTiles(context, manualLines),
        ],
        if (optionLines.isNotEmpty) ...[
          _sectionHeader(context, 'Options / additional handling', '${optionLines.length} priced line(s)'),
          ..._lineTiles(context, optionLines),
        ],
      ],
    );
  }

  Widget _sectionHeader(BuildContext context, String title, [String? suffix]) {
    return Padding(
      padding: const EdgeInsets.only(top: 10, bottom: 6),
      child: Row(
        children: [
          Text(title, style: Theme.of(context).textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w700)),
          if (suffix != null) ...[
            const SizedBox(width: 8),
            Text(suffix, style: Theme.of(context).textTheme.labelSmall?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant)),
          ],
        ],
      ),
    );
  }

  static List<Widget> _lineTiles(BuildContext context, List<Map<String, dynamic>> lines) {
    final widgets = <Widget>[];
    for (var i = 0; i < lines.length; i++) {
      widgets.add(_lineTile(context, lines[i]));
      if (i < lines.length - 1) widgets.add(const Divider(height: 1));
    }
    return widgets;
  }

  // Reserve/REST dimensions are planning data, not customer line dimensions.
  static String _withoutRestDimensions(String input) => input
      .replaceAll(RegExp(r'(?:\s*[·;|]\s*)?\bREST\s+\d+\s*:\s*\d+(?:[.,]\d+)?\s*mm(?:\s*,\s*\d+\s*:\s*\d+(?:[.,]\d+)?\s*mm)*', caseSensitive: false), '')
      .replaceAll(RegExp(r'(?:\s*[·;|,]\s*)?\b(?:REST|Restlänge)\s*[:=]?\s*\d+(?:[.,]\d+)?\s*(?:mm|m)?\b', caseSensitive: false), '')
      .replaceAll(RegExp(r'\s*[·;|,]\s*$'), '').trim();

  static Widget _lineTile(BuildContext context, Map<String, dynamic> line) {
    final unitPrice = _num(line['unitPrice']);
    final netUnitPrice = line.containsKey('netUnitPrice') ? _num(line['netUnitPrice']) : unitPrice;
    final grossAmount = _num(line['amount']);
    final discountPct = _num(line['discountPct']);
    final discountAmount = _num(line['discountAmount']);
    final netAmount = line.containsKey('netAmount') ? _num(line['netAmount']) : grossAmount;
    final note = _withoutRestDimensions('${line['note'] ?? ''}');
    final unit = _formatUnitLabel('${line['unit'] ?? ''}');
    final subtitleParts = <String>[
      'Qty ${line['quantity'] ?? 1} $unit',
      if (unitPrice > 0) '${_moneyFormat.format(unitPrice)} / $unit',
      if (discountPct > 0) 'Rabatt ${discountPct.toStringAsFixed(discountPct % 1 == 0 ? 0 : 2)} %',
      if (discountPct > 0 && netUnitPrice > 0) 'nach Rabatt ${_moneyFormat.format(netUnitPrice)} / $unit',
      if (discountAmount > 0) '−${_moneyFormat.format(discountAmount)}',
      if (note.isNotEmpty) note,
    ];
    final specialColorAmount = _num(line['specialColorAmount']);
    return ListTile(
      dense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 8),
      title: Text(_withoutRestDimensions('${line['label'] ?? 'Line'}'),
          maxLines: 2, overflow: TextOverflow.ellipsis),
      subtitle: Text(subtitleParts.join(' · '), maxLines: 2, overflow: TextOverflow.ellipsis),
      trailing: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Text(_moneyFormat.format(netAmount)),
          if (specialColorAmount > 0)
            Text(
              'SF +${_moneyFormat.format(specialColorAmount)}',
              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    color: Theme.of(context).colorScheme.tertiary,
                  ),
            ),
        ],
      ),
    );
  }

  static double _sectionNetTotal(List<Map<String, dynamic>> lines) => lines.fold<double>(
        0,
        (sum, line) => sum + _num(line.containsKey('netAmount') ? line['netAmount'] : line['amount']),
      );
}

class _CollapsibleLinesSection extends StatelessWidget {
  const _CollapsibleLinesSection({
    required this.title,
    required this.lines,
    required this.total,
  });

  final String title;
  final List<Map<String, dynamic>> lines;
  final double total;

  @override
  Widget build(BuildContext context) {
    return ExpansionTile(
      tilePadding: const EdgeInsets.symmetric(horizontal: 8),
      childrenPadding: EdgeInsets.zero,
      initiallyExpanded: false,
      title: Text(
        title,
        style: Theme.of(context).textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w700),
      ),
      subtitle: Text(
        '${lines.length} line(s)',
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
      ),
      trailing: Text(
        _moneyFormat.format(total),
        style: Theme.of(context).textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w700),
      ),
      children: _LinesTab._lineTiles(context, lines),
    );
  }
}

class _BomTab extends StatelessWidget {
  const _BomTab({required this.result});

  final CalculatorResult result;

  @override
  Widget build(BuildContext context) {
    final glassRows = result.glassLines;
    final hasBom = [
      result.baseBom,
      result.calculatedBom,
      result.effectiveSetBom,
      result.manualBom,
      result.derivedAccessories,
      result.setDeltaBom,
      result.optionBom,
    ].any((rows) => rows.isNotEmpty);
    if (!hasBom && glassRows.isEmpty) {
      return const Center(child: Text('No calculated BOM or glass lines yet.'));
    }

    return ListView(
      padding: const EdgeInsets.all(12),
      children: [
        if (glassRows.isNotEmpty) ...[
          Text('Glass lines', style: Theme.of(context).textTheme.titleSmall),
          const SizedBox(height: 6),
          for (final row in glassRows)
            ListTile(
              dense: true,
              contentPadding: const EdgeInsets.symmetric(horizontal: 8),
              title: Text('${row['module'] ?? 'module'} · ${row['catalog_name'] ?? row['glass_type_code'] ?? 'glass'}'),
              subtitle: Text(
                '${_glassDimensions(row)} · '
                '${row['area_m2'] ?? 0} m² · Article ${row['article_no'] ?? '—'} · '
                'Unit price ${row['unit_price'] == null ? '—' : _moneyFormat.format(_num(row['unit_price']))}',
              ),
            ),
          const Divider(height: 24),
        ],
        _BomSection(
          title: 'Effective calculated set',
          subtitle: 'Physical construction after segment overrides. Not added to price as ordinary options.',
          rows: result.effectiveSetBom,
        ),
        _BomSection(
          title: 'Standard set',
          subtitle: 'Comparison basis from the matched rule-matrix row.',
          rows: result.baseBom,
        ),
        _BomSection(
          title: 'Set delta / Abzug',
          subtitle: 'Only the difference between effective and standard set is price-relevant.',
          rows: result.setDeltaBom,
        ),
        _BomSection(
          title: 'Derived accessories',
          subtitle: 'Automatically calculated from the effective profile BOM.',
          rows: result.derivedAccessories,
        ),
        _BomSection(
          title: 'Manual components',
          subtitle: 'User-added positions stored separately from calculated segments.',
          rows: result.manualBom,
        ),
        _BomSection(
          title: 'Ordinary options',
          subtitle: 'Additional catalog options outside the base construction.',
          rows: result.optionBom,
        ),
      ],
    );
  }

  String _glassDimensions(Map<String, dynamic> row) {
    final saved = '${row['dimensions'] ?? ''}'.trim();
    if (saved.isNotEmpty) return saved;
    return '${row['quantity'] ?? 0}x${_formatLengthNumber(_num(row['width_mm']))}x${_formatLengthNumber(_num(row['length_mm']))} mm';
  }
}

class _BomSection extends StatelessWidget {
  const _BomSection({required this.title, required this.subtitle, required this.rows});

  final String title;
  final String subtitle;
  final List<Map<String, dynamic>> rows;

  @override
  Widget build(BuildContext context) {
    if (rows.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: Theme.of(context).textTheme.titleSmall),
          const SizedBox(height: 2),
          Text(subtitle, style: Theme.of(context).textTheme.bodySmall),
          const SizedBox(height: 6),
          for (final row in rows) _CalculatedBomTile(row: row),
        ],
      ),
    );
  }
}

class _CalculatedBomTile extends StatelessWidget {
  const _CalculatedBomTile({required this.row});

  final Map<String, dynamic> row;

  @override
  Widget build(BuildContext context) {
    final segments = (row['segments'] as List? ?? const [])
        .whereType<Map>()
        .map((entry) => Map<String, dynamic>.from(entry))
        .toList(growable: false);
    return ExpansionTile(
      tilePadding: const EdgeInsets.symmetric(horizontal: 8),
      childrenPadding: const EdgeInsets.fromLTRB(24, 0, 8, 8),
      initiallyExpanded: segments.isNotEmpty,
      title: Text('${row['name'] ?? row['article_no'] ?? 'BOM line'}'),
      subtitle: Text(
        'Article: ${row['article_no'] ?? '—'} · Qty: ${row['quantity'] ?? 1} ${row['unit_code'] ?? ''}',
      ),
      children: [
        for (final segment in segments)
          Align(
            alignment: Alignment.centerLeft,
            child: Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Text(
                '${segment['module'] ?? 'module'}: ${segment['quantity'] ?? 0} × '
                '${_formatLengthNumber(_num(segment['length_mm']))} mm'
                '${_num(segment['split_count']) > 1 ? ' (split ${segment['split_count']} from ${_formatLengthNumber(_num(segment['original_length_mm']))} mm)' : ''}',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          ),
      ],
    );
  }
}

class _SimpleRowsTab extends StatelessWidget {
  const _SimpleRowsTab({
    required this.rows,
    required this.empty,
  });

  final List<Map<String, dynamic>> rows;
  final String empty;

  @override
  Widget build(BuildContext context) {
    if (rows.isEmpty) return Center(child: Text(empty));
    return ListView.separated(
      padding: const EdgeInsets.all(12),
      itemCount: rows.length,
      separatorBuilder: (_, __) => const Divider(height: 1),
      itemBuilder: (context, index) {
        final row = rows[index];
        final title = row['name'] ?? row['step'] ?? row['article_no'] ?? 'Row ${index + 1}';
        final subtitle = row.entries
            .where((entry) => !['name', 'step'].contains(entry.key))
            .take(4)
            .map((entry) => '${entry.key}: ${entry.value}')
            .join(' · ');
        return ListTile(
          dense: true,
          title: Text('$title'),
          subtitle: Text(subtitle, maxLines: 2, overflow: TextOverflow.ellipsis),
        );
      },
    );
  }
}

class _SearchableOptionField<T extends Object> extends StatefulWidget {
  const _SearchableOptionField({
    required this.label,
    required this.controller,
    required this.focusNode,
    required this.options,
    required this.displayStringForOption,
    required this.onSelected,
    this.searchStringForOption,
    this.leadingBuilder,
    this.hintText,
    this.enabled = true,
  });

  final String label;
  final String? hintText;
  final TextEditingController controller;
  final FocusNode focusNode;
  final List<T> options;
  final String Function(T option) displayStringForOption;
  final String Function(T option)? searchStringForOption;
  final Widget Function(T option)? leadingBuilder;
  final ValueChanged<T> onSelected;
  final bool enabled;

  @override
  State<_SearchableOptionField<T>> createState() => _SearchableOptionFieldState<T>();
}

class _SearchableOptionFieldState<T extends Object> extends State<_SearchableOptionField<T>> {
  final _layerLink = LayerLink();
  OverlayEntry? _overlayEntry;
  bool _isSelectingOption = false;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_handleInputChanged);
    widget.focusNode.addListener(_handleFocusChanged);
  }

  @override
  void didUpdateWidget(covariant _SearchableOptionField<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_handleInputChanged);
      widget.controller.addListener(_handleInputChanged);
    }
    if (oldWidget.focusNode != widget.focusNode) {
      oldWidget.focusNode.removeListener(_handleFocusChanged);
      widget.focusNode.addListener(_handleFocusChanged);
    }

    if (!widget.enabled || widget.options.isEmpty) {
      _hideOverlay();
      return;
    }
    if (widget.focusNode.hasFocus) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && widget.focusNode.hasFocus) _showOrUpdateOverlay();
      });
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_handleInputChanged);
    widget.focusNode.removeListener(_handleFocusChanged);
    _hideOverlay();
    super.dispose();
  }

  void _handleInputChanged() {
    if (_isSelectingOption || !widget.focusNode.hasFocus) return;
    _showOrUpdateOverlay();
  }

  void _handleFocusChanged() {
    if (widget.focusNode.hasFocus) {
      _showOrUpdateOverlay();
      return;
    }
    Future<void>.delayed(const Duration(milliseconds: 120), () {
      if (!mounted || widget.focusNode.hasFocus || _isSelectingOption) return;
      _hideOverlay();
    });
  }

  List<T> _filteredOptions() {
    if (!widget.enabled) return <T>[];
    final query = _normalize(widget.controller.text);
    return widget.options.where((option) {
      if (query.isEmpty) return true;
      final searchable = widget.searchStringForOption?.call(option) ?? widget.displayStringForOption(option);
      return _normalize(searchable).contains(query);
    }).take(250).toList(growable: false);
  }

  void _showOrUpdateOverlay() {
    if (!widget.enabled || !mounted) {
      _hideOverlay();
      return;
    }

    final rows = _filteredOptions();
    if (rows.isEmpty) {
      _hideOverlay();
      return;
    }

    if (_overlayEntry == null) {
      _overlayEntry = OverlayEntry(builder: (_) => _buildOverlay());
      Overlay.of(context).insert(_overlayEntry!);
    } else {
      _overlayEntry!.markNeedsBuild();
    }
  }

  void _hideOverlay() {
    _overlayEntry?.remove();
    _overlayEntry = null;
  }

  Widget _buildOverlay() {
    final box = context.findRenderObject() as RenderBox?;
    final width = box?.size.width ?? 520.0;
    final rows = _filteredOptions();
    if (rows.isEmpty) return const SizedBox.shrink();

    return Positioned.fill(
      child: CompositedTransformFollower(
        link: _layerLink,
        showWhenUnlinked: false,
        targetAnchor: Alignment.bottomLeft,
        followerAnchor: Alignment.topLeft,
        offset: const Offset(0, 4),
        child: Align(
          alignment: Alignment.topLeft,
          child: Material(
            elevation: 6,
            borderRadius: BorderRadius.circular(12),
            clipBehavior: Clip.antiAlias,
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: 260,
                minWidth: width,
                maxWidth: width,
              ),
              child: ListView.separated(
                padding: EdgeInsets.zero,
                shrinkWrap: true,
                itemCount: rows.length,
                separatorBuilder: (_, __) => const Divider(height: 1),
                itemBuilder: (context, index) {
                  final option = rows[index];
                  return Listener(
                    onPointerDown: (_) => _isSelectingOption = true,
                    onPointerUp: (_) => Future<void>.microtask(() {
                      if (mounted) _isSelectingOption = false;
                    }),
                    onPointerCancel: (_) => _isSelectingOption = false,
                    child: ListTile(
                      dense: true,
                      leading: widget.leadingBuilder?.call(option),
                      title: Text(
                        widget.displayStringForOption(option),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      onTap: () {
                        final label = widget.displayStringForOption(option);
                        try {
                          _hideOverlay();
                          widget.controller.value = TextEditingValue(
                            text: label,
                            selection: TextSelection.collapsed(offset: label.length),
                          );
                          widget.onSelected(option);
                        } finally {
                          _isSelectingOption = false;
                        }
                      },
                    ),
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return CompositedTransformTarget(
      link: _layerLink,
      child: TextField(
        controller: widget.controller,
        focusNode: widget.focusNode,
        enabled: widget.enabled,
        decoration: InputDecoration(
          labelText: widget.label,
          hintText: widget.hintText,
          prefixIcon: const Icon(Icons.search),
          suffixIcon: IconButton(
            tooltip: 'Show list',
            onPressed: widget.enabled
                ? () {
                    widget.focusNode.requestFocus();
                    widget.controller.selection = TextSelection.collapsed(offset: widget.controller.text.length);
                    _showOrUpdateOverlay();
                  }
                : null,
            icon: const Icon(Icons.expand_more),
          ),
        ),
        onTap: () {
          widget.focusNode.requestFocus();
          widget.controller.selection = TextSelection.collapsed(offset: widget.controller.text.length);
          _showOrUpdateOverlay();
        },
      ),
    );
  }
}

class _ScrollableDataTable extends StatefulWidget {
  const _ScrollableDataTable({
    required this.dataTable,
  });

  final DataTable dataTable;

  @override
  State<_ScrollableDataTable> createState() => _ScrollableDataTableState();
}

class _ScrollableDataTableState extends State<_ScrollableDataTable> {
  final _verticalController = ScrollController();
  final _horizontalController = ScrollController();

  @override
  void dispose() {
    _verticalController.dispose();
    _horizontalController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final table = Scrollbar(
      controller: _horizontalController,
      thumbVisibility: true,
      child: SingleChildScrollView(
        controller: _horizontalController,
        scrollDirection: Axis.horizontal,
        child: widget.dataTable,
      ),
    );

    final scrollable = Scrollbar(
      controller: _verticalController,
      thumbVisibility: true,
      child: SingleChildScrollView(
        controller: _verticalController,
        child: table,
      ),
    );

    return scrollable;
  }
}

class _ScrollableResultCard extends StatefulWidget {
  const _ScrollableResultCard({required this.child});

  final Widget child;

  @override
  State<_ScrollableResultCard> createState() => _ScrollableResultCardState();
}

class _ScrollableResultCardState extends State<_ScrollableResultCard> {
  final _controller = ScrollController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scrollbar(
      controller: _controller,
      thumbVisibility: true,
      child: SingleChildScrollView(
        controller: _controller,
        padding: const EdgeInsets.all(12),
        child: widget.child,
      ),
    );
  }
}

class _DropdownField extends StatelessWidget {
  const _DropdownField({
    required this.label,
    required this.value,
    required this.options,
    required this.idSelector,
    required this.onChanged,
    this.emptyLabel,
    this.enabled = true,
  });

  final String label;
  final String? value;
  final List<CalculatorOption> options;
  final String Function(CalculatorOption option) idSelector;
  final ValueChanged<String?> onChanged;
  final String? emptyLabel;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final selectedValue = options.any((entry) => idSelector(entry) == value) ? value : null;
    return DropdownButtonFormField<String>(
      initialValue: selectedValue,
      isExpanded: true,
      decoration: InputDecoration(labelText: label),
      items: [
        if (emptyLabel != null) DropdownMenuItem(value: '', child: Text(emptyLabel!)),
        for (final option in options)
          DropdownMenuItem(
            value: idSelector(option),
            child: Text(option.label, overflow: TextOverflow.ellipsis),
          ),
      ],
      onChanged: enabled
          ? (next) => onChanged(next == '' ? null : next)
          : null,
    );
  }
}

class _TemplateDropdown extends StatelessWidget {
  const _TemplateDropdown({
    required this.value,
    required this.templates,
    required this.onChanged,
  });

  final String? value;
  final List<CalculatorTemplateOption> templates;
  final ValueChanged<String?> onChanged;

  @override
  Widget build(BuildContext context) {
    final selectedValue = templates.any((entry) => entry.id == value) ? value : null;
    return DropdownButtonFormField<String>(
      initialValue: selectedValue,
      isExpanded: true,
      decoration: const InputDecoration(labelText: 'Configurator template'),
      items: [
        const DropdownMenuItem(value: '', child: Text('— Select template —')),
        for (final template in templates)
          DropdownMenuItem(
            value: template.id,
            child: Text('${template.name} · ${template.productFamilyName}', overflow: TextOverflow.ellipsis),
          ),
      ],
      onChanged: (next) => onChanged(next == '' ? null : next),
    );
  }
}

class _TemplateInfoCard extends StatelessWidget {
  const _TemplateInfoCard({required this.template});

  final CalculatorTemplateOption template;

  @override
  Widget build(BuildContext context) {
    return Card(
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(template.name, style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 6),
            Text('Code: ${template.code}'),
            Text('Template family: ${template.productFamilyCode} / ${template.productFamilyName}'),
            if (template.code != 'einzelteile') Text('Material variant: ${template.defaultValues['material_variant'] ?? '—'}'),
            const SizedBox(height: 12),
            Text(template.code == 'einzelteile' ? 'Profile, Glas, Zubehör und Dienstleistungen. Preise werden je Position berechnet.' : 'CalculationService resolves imported pricing family codes like SKY / TD / FLT / VS when live templates are linked to legacy families.'),
          ],
        ),
      ),
    );
  }
}

class _NumberField extends StatelessWidget {
  const _NumberField({
    required this.label,
    required this.controller,
    required this.onChanged,
    this.focusNode,
    this.suffixText = 'mm',
    this.errorText,
  });

  final String label;
  final TextEditingController controller;
  final ValueChanged<String> onChanged;
  final FocusNode? focusNode;
  final String suffixText;
  final String? errorText;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 220,
      child: TextField(
        controller: controller,
        focusNode: focusNode,
        keyboardType: TextInputType.number,
        decoration: InputDecoration(
          labelText: label,
          suffixText: suffixText,
          errorText: errorText,
        ),
        onChanged: onChanged,
      ),
    );
  }
}

class _SummaryRow extends StatelessWidget {
  const _SummaryRow(this.label, this.value);

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 7),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(width: 150, child: Text(label, style: Theme.of(context).textTheme.labelLarge)),
          Expanded(child: Text(value.isEmpty ? '—' : value)),
        ],
      ),
    );
  }
}

class _HintCard extends StatelessWidget {
  const _HintCard({
    required this.icon,
    required this.title,
    required this.text,
  });

  final IconData icon;
  final String title;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Card(
      elevation: 0,
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: Theme.of(context).textTheme.titleSmall),
                  const SizedBox(height: 4),
                  Text(text),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ErrorCard extends StatelessWidget {
  const _ErrorCard({
    required this.title,
    required this.message,
    this.onRetry,
  });

  final String title;
  final String message;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    return Card(
      color: Theme.of(context).colorScheme.errorContainer,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 8),
            Text(message),
            if (onRetry != null) ...[
              const SizedBox(height: 12),
              OutlinedButton.icon(
                onPressed: onRetry,
                icon: const Icon(Icons.refresh),
                label: const Text('Retry'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _MetricChip extends StatelessWidget {
  const _MetricChip({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Chip(label: Text('$label: $value'));
  }
}

class _ColorPreviewData {
  const _ColorPreviewData({
    required this.displayCode,
    required this.color,
    required this.isStandard,
  });

  final String displayCode;
  final Color? color;
  final bool isStandard;
}

_ColorPreviewData? _colorPreviewDataFor(CalculatorContext contextData, String? rawCode) {
  final code = _normalizeRalCode(rawCode);
  if (code == null) return null;

  final colorOptions = contextData.references['colors'] ?? const <CalculatorOption>[];
  final ralColorOptions = contextData.references['ral_colors'] ?? const <CalculatorOption>[];

  final isStandard = colorOptions.any((option) => _normalizeRalCode(option.code) == code);
  CalculatorOption? match;
  for (final option in [...colorOptions, ...ralColorOptions]) {
    if (_normalizeRalCode(option.code) == code) {
      match = option;
      break;
    }
  }

  final color = _colorFromHex(
    _stringFromRaw(match?.raw['color_hex'] ?? match?.raw['colorHex'] ?? match?.raw['metadata_json']?['color_hex']),
  );

  return _ColorPreviewData(
    displayCode: RegExp(r'^\d{4}$').hasMatch(code) ? 'RAL $code' : code,
    color: color,
    isStandard: isStandard,
  );
}

class _StepDefinition {
  const _StepDefinition(this.key, this.title, this.icon);

  final String key;
  final String title;
  final IconData icon;
}

class _RoofModelStepState {
  const _RoofModelStepState({
    required this.required,
    required this.options,
    required this.familyModelsCount,
  });

  final bool required;
  final List<CalculatorOption> options;
  final int familyModelsCount;

  CalculatorOption? selectedForCode(String? modelCode) {
    if (modelCode == null || modelCode.trim().isEmpty) return null;
    for (final option in options) {
      if (option.code == modelCode) return option;
    }
    return null;
  }

  bool isSelected(String? modelCode) {
    if (!required) return true;
    return selectedForCode(modelCode) != null;
  }
}

_RoofModelStepState _roofModelStateFor(
  CalculatorContext calculatorContext,
  CalculatorDraft draft,
  CalculatorTemplateOption? selectedTemplate,
) {
  final familyId = selectedTemplate?.productFamilyId ?? draft.productFamilyId;
  if (familyId == null || familyId.isEmpty) {
    return const _RoofModelStepState(
      required: false,
      options: [],
      familyModelsCount: 0,
    );
  }

  final allModels = calculatorContext.references['roof_models'] ?? const <CalculatorOption>[];
  final familyModels = allModels.where((option) {
    return _roofModelString(option.raw['product_family_id']) == familyId;
  }).toList(growable: false);

  if (familyModels.isEmpty) {
    return const _RoofModelStepState(
      required: false,
      options: [],
      familyModelsCount: 0,
    );
  }

  final templateId = draft.templateId;
  if (templateId == null || templateId.isEmpty) {
    return _RoofModelStepState(
      required: true,
      options: const [],
      familyModelsCount: familyModels.length,
    );
  }

  final templateModels = familyModels.where((option) {
    final optionTemplateId = _roofModelString(
      option.raw['configurator_template_id'] ?? option.raw['template_id'],
    );

    return optionTemplateId == templateId;
  }).toList(growable: false);

  return _RoofModelStepState(
    required: true,
    options: templateModels,
    familyModelsCount: familyModels.length,
  );
}

String? _roofModelString(dynamic value) {
  if (value == null) return null;
  final text = '$value'.trim();
  return text.isEmpty ? null : text;
}

String _priceSignature(CalculatorDraft draft) {
  final input = Map<String, dynamic>.from(draft.toCalculationJson())
    ..remove('quote_no_external')
    ..remove('submission_date')
    ..remove('external_notes')
    ..remove('branding')
    ..remove('language_code');
  // Post positions only move posts in the previews and the 3D model, they do not change the price.
  (input['roof'] as Map?)?.remove('post_positions');
  return jsonEncode(_stablePriceValue(input));
}

dynamic _stablePriceValue(dynamic value) {
  if (value is Map) {
    final entries = value.entries
        .map((entry) => MapEntry(entry.key.toString(), entry.value))
        .toList()
      ..sort((a, b) => a.key.compareTo(b.key));
    return {
      for (final entry in entries)
        if (entry.value != null) entry.key: _stablePriceValue(entry.value),
    };
  }
  if (value is List) return value.map(_stablePriceValue).toList();
  if (value is num && value.toDouble().isFinite && value == value.roundToDouble()) {
    return value.toInt();
  }
  return value;
}

bool _isStepComplete(String key, CalculatorDraft draft) {
  switch (key) {
    case 'product':
      return (draft.organizationId ?? '').trim().isNotEmpty &&
          (draft.productFamilyId ?? '').trim().isNotEmpty &&
          draft.priceMode.trim().isNotEmpty &&
          (draft.quoteNoExternal ?? '').trim().isNotEmpty;
    case 'template':
      return draft.templateId != null && (!draft.isEinzelteile || !draft.reclamation ||
          (draft.reclamationReason ?? '').trim().isNotEmpty);
    case 'model':
      return draft.modelCode != null;
    case 'dimensions':
      return draft.widthMm != null && draft.depthMm != null;
    case 'covering':
      return true;
    case 'markise':
      return draft.markiseEnabled && draft.markiseSelections.isNotEmpty;
    case 'color':
      return draft.colorCode != null;
    case 'set_contents':
      return draft.setContents.isNotEmpty;
    case 'accessory':
      return draft.setContents.isNotEmpty;
    case 'options':
      return draft.options.isNotEmpty;
    case 'delivery':
      return draft.handoverTypeCode != null;
    case 'summary':
      return draft.templateId != null && (draft.isEinzelteile ? draft.options.isNotEmpty : draft.widthMm != null && draft.depthMm != null);
    default:
      return false;
  }
}


String? _stepValidationMessage(
  String key,
  CalculatorDraft draft,
  _RoofModelStepState roofModelState,
) {
  switch (key) {
    case 'product':
      final missing = <String>[
        if ((draft.organizationId ?? '').trim().isEmpty) 'Customer',
        if ((draft.productFamilyId ?? '').trim().isEmpty) 'Product family',
        if (draft.priceMode.trim().isEmpty) 'Price mode',
        if ((draft.quoteNoExternal ?? '').trim().isEmpty) 'Kommission name',
      ];
      return missing.isEmpty
          ? null
          : 'Fill all required Product fields: ${missing.join(', ')}. Quote notes remain optional.';
    case 'template':
      return (draft.templateId ?? '').trim().isEmpty
          ? 'Select a configurator template before continuing.'
          : draft.isEinzelteile && draft.reclamation && (draft.reclamationReason ?? '').trim().isEmpty
              ? 'Bitte Reklamationsgrund eingeben.'
              : null;
    case 'model':
      if (!roofModelState.required) return null;
      return roofModelState.isSelected(draft.modelCode)
          ? null
          : 'Select a roof model / construction type before continuing.';
    case 'dimensions':
      if (roofModelState.required && draft.roofAngleDeg == null &&
          ((draft.roofRearHeightMm ?? draft.heightMm) == null || draft.roofFrontHeightMm == null)) {
        return 'Enter the roof angle when roof heights are omitted.';
      }
      return null;
    case 'color':
      return (draft.colorCode ?? '').trim().isEmpty
          ? 'Select a color before continuing.'
          : null;
    default:
      return null;
  }
}

/*
int _accessorySourceItemCountFromDraft(CalculatorDraft draft) {
  var count = 0;
  for (final tab in draft.setContents) {
    for (final item in tab.items) {
      if (!item.enabled) continue;
      final itemTypeCode = (item.itemTypeCode ?? '').trim().toLowerCase();
      if (itemTypeCode == 'accessory' || itemTypeCode.contains('accessory')) {
        count += 1;
      }
    }
  }
  return count;
}
*/

/*
String _stepHint(String key, CalculatorDraft draft) {
  switch (key) {
    case 'product':
      return draft.priceMode;
    case 'template':
      return draft.templateId == null ? 'not selected' : 'selected';
    case 'model':
      return draft.modelCode ?? 'optional';
    case 'dimensions':
      return [draft.widthMm, draft.depthMm, draft.heightMm].whereType<int>().join(' × ');
    case 'covering':
      return draft.coveringCode ?? 'optional';
    case 'color':
      return draft.colorCode ?? 'optional';
    case 'set_contents':
      return draft.setContents.isEmpty
          ? 'auto from rule set'
          : '${draft.setContents.length} block(s), ${draft.setContents.fold<int>(0, (sum, tab) => sum + tab.items.length)} items';
    case 'accessory':
      final accessorySourceItems = _accessorySourceItemCountFromDraft(draft);
      return accessorySourceItems == 0
          ? (draft.setContents.isEmpty ? 'none' : 'from Set contents')
          : '$accessorySourceItems source item(s)';
    case 'options':
      return draft.options.isEmpty ? 'none' : '${draft.options.length} selected';
    case 'delivery':
      return draft.handoverTypeCode ?? 'optional';
    case 'summary':
      return 'review';
    default:
      return '';
  }
}

 */

String _joinDistinctTextParts(Iterable<String?> values) {
  final result = <String>[];
  final normalized = <String>{};
  for (final raw in values) {
    final value = raw?.trim();
    if (value == null || value.isEmpty) continue;
    final key = _normalize(value);
    if (key.isEmpty || normalized.contains(key)) continue;
    normalized.add(key);
    result.add(value);
  }
  return result.isEmpty ? 'Option' : result.join(' · ');
}


double _weightValue(Map<String, dynamic> weights, String key) {
  final value = weights[key];
  if (value is num) return value.toDouble();
  return double.tryParse('$value') ?? 0;
}

bool _weightComplete(Map<String, dynamic> weights, String key) {
  final value = weights[key];
  return value is bool ? value : true;
}

String _weightText(Map<String, dynamic> weights, String valueKey, String completeKey) {
  final value = _weightValue(weights, valueKey);
  final complete = _weightComplete(weights, completeKey);
  if (value <= 0 && !complete) return '—';
  return '${value.toStringAsFixed(1)} kg${complete ? '' : '*'}';
}

double _glassWeightKg(double areaM2, String? coveringCode) {
  final match = RegExp(r'(\d+(?:[.,]\d+)?)\s*(?:_?mm)?', caseSensitive: false)
      .firstMatch(coveringCode ?? '');
  final thickness = match == null ? 0 : double.tryParse(match.group(1)!.replaceAll(',', '.')) ?? 0;
  return areaM2 * thickness * 2.5;
}

int _isoWeekNumber(DateTime date) {
  final normalized = DateTime(date.year, date.month, date.day);
  final thursday = normalized.add(Duration(days: 4 - normalized.weekday));
  final firstThursday = DateTime(thursday.year, 1, 4);
  final weekOne = firstThursday.add(Duration(days: 4 - firstThursday.weekday));
  return 1 + thursday.difference(weekOne).inDays ~/ 7;
}

String? _normalizeRalCode(String? value) {
  if (value == null) return null;
  final normalized = value.trim().toUpperCase().replaceFirst(RegExp(r'^RAL\s*'), '').replaceAll(RegExp(r'\s+'), '');
  return normalized.isEmpty ? null : normalized;
}

String? _stringFromRaw(dynamic value) {
  if (value == null) return null;
  final text = '$value'.trim();
  return text.isEmpty ? null : text;
}

Color? _colorFromHex(String? value) {
  if (value == null) return null;
  final normalized = value.trim().replaceFirst('#', '');
  if (!RegExp(r'^[0-9a-fA-F]{6}$').hasMatch(normalized)) return null;
  return Color(int.parse('FF$normalized', radix: 16));
}

String _normalize(String value) {
  return value.toLowerCase().replaceAll(RegExp(r'[^a-z0-9äöüß]+'), ' ').trim();
}

String _formatDecimalNumber(num value) {
  if (value % 1 == 0) return value.toInt().toString();
  final fixed = value.toStringAsFixed(3).replaceFirst(RegExp(r'0+$'), '').replaceFirst(RegExp(r'\.$'), '');
  return fixed.replaceAll('.', ',');
}

String _formatLengthNumber(num value) => value.round().toString();

String? _formatLengthMm(num? value) {
  if (value == null || value <= 1) return null;
  return '${_formatLengthNumber(value)} mm';
}

num _num(dynamic value) {
  if (value is num) return value;
  if (value == null) return 0;
  return num.tryParse('$value') ?? 0;
}

extension _FirstOrNull<T> on Iterable<T> {
  T? get firstOrNull => isEmpty ? null : first;
}
