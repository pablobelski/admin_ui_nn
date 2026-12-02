import 'dart:convert';
import 'dart:typed_data';

import '../../../core/http/api_client.dart';
import '../../../core/http/job_updates.dart';
import 'calculator_models.dart';

class CalculatorRepository {
  const CalculatorRepository(this._client, this.jobUpdates);

  final ApiClient _client;
  final JobUpdates jobUpdates;

  Future<CalculatorContext> fetchContext() async {
    final response = await _client.getJson('/api/internal/calculator/context');
    return CalculatorContext.fromJson(response);
  }

  Future<CalculatorSetContentsPreview> fetchSetContents(CalculatorDraft draft) async {
    final response = await _client.postJson(
      '/api/internal/calculator/set-contents',
      body: draft.toCalculationJson(),
    );
    return CalculatorSetContentsPreview.fromJson(response);
  }

  Future<CalculatorResult> calculate(CalculatorDraft draft) async {
    final response = await _client.postJson(
      '/api/internal/calculator/calculate',
      body: draft.toCalculationJson(),
    );
    return CalculatorResult.fromJson(response);
  }

  Future<String?> previewQuoteNumber({
    String? organizationId,
    required String commissionName,
  }) async {
    final response = await _client.postJson(
      '/api/internal/calculator/quote-number-preview',
      body: {
        if (organizationId != null && organizationId.isNotEmpty) 'organization_id': organizationId,
        'quote_no_external': commissionName,
      },
    );
    return _repoNullableString(response['quote_no'] ?? response['quoteNo']);
  }

  Future<LoadedQuote> loadQuoteForWorkspace(String quoteId) async {
    final response = await _client.postJson(
      '/api/internal/calculator/load-quote',
      body: {
        'quote_id': quoteId,
      },
    );
    return LoadedQuote.fromJson(response);
  }

  Future<SavedQuote> saveQuote(
    CalculatorDraft draft, {
    SaveQuoteMode mode = SaveQuoteMode.asNew,
    String? baseQuoteId,
    String? geometryPreviewFileId,
    String? expandedGeometryPreviewFileId,
  }) async {
    final workspaceInput = draft.toWorkspaceJson();
    final printAssets = <String, dynamic>{};
    if (geometryPreviewFileId != null && geometryPreviewFileId.isNotEmpty) {
      printAssets['geometryPreview'] = {
        'fileId': geometryPreviewFileId,
        'contentType': 'image/png',
        'variant': 'geometry_only',
        'width': 450,
        'height': 305,
      };
    }
    if (expandedGeometryPreviewFileId != null &&
        expandedGeometryPreviewFileId.isNotEmpty) {
      printAssets['expandedGeometryPreview'] = {
        'fileId': expandedGeometryPreviewFileId,
        'contentType': 'image/png',
        'variant': 'geometry_expanded',
        'width': 2400,
        'height': 1520,
        'logicalWidth': 1200,
        'logicalHeight': 760,
      };
    }
    if (printAssets.isNotEmpty) {
      workspaceInput['printAssets'] = printAssets;
    }

    final response = await _client.postJson(
      '/api/internal/calculator/save-quote',
      body: {
        'input': draft.toCalculationJson(),
        'workspace_input': workspaceInput,
        'mode': mode.apiValue,
        if (baseQuoteId != null && baseQuoteId.isNotEmpty) 'base_quote_id': baseQuoteId,
      },
    );

    final quote = response['quote'];
    if (quote is Map) {
      return SavedQuote.fromJson(Map<String, dynamic>.from(quote));
    }

    return SavedQuote.fromJson(response);
  }

  Future<void> saveQuotePrintAssets(
    String quoteId, {
    required String geometryPreviewFileId,
    required String expandedGeometryPreviewFileId,
    required List<String> expandedGeometryPreviewWarnings,
    required bool expandedGeometryPreviewWarningsIncluded,
    String? schematicPreviewFileId,
  }) async {
    await _client.postJson('/api/internal/calculator/print-assets', body: {
      'quote_id': quoteId,
      'geometry_preview_file_id': geometryPreviewFileId,
      'expanded_geometry_preview_file_id': expandedGeometryPreviewFileId,
      'expanded_geometry_preview_warnings': expandedGeometryPreviewWarnings,
      'expanded_geometry_preview_warnings_included':
          expandedGeometryPreviewWarningsIncluded,
      if (schematicPreviewFileId != null) 'schematic_preview_file_id': schematicPreviewFileId,
    });
  }

  Future<PrintDialogData> fetchPrintDialogData(String quoteId) async {
    final response = await _client.getJson(
      '/api/internal/calculator/print',
      query: {'quote_id': quoteId},
    );
    return PrintDialogData.fromJson(response);
  }

  Future<BackgroundOperationResult> printPdf({
    required String quoteId,
    String? documentTemplateId,
    List<String> documentTemplateIds = const [],
    String? documentBatchId,
    String? sourceDocumentBatchId,
    bool useDefaultBatch = false,
    bool? splitOutput,
    bool? includeGeometryPreview,
    bool? includeGeometryWarnings,
    bool? includeSchematicPreview,
    bool geometryPreviewOnly = false,
  }) async {
    final response = await _client.postJson(
      '/api/internal/calculator/print',
      body: {
        'quote_id': quoteId,
        if (sourceDocumentBatchId != null) 'source_document_batch_id': sourceDocumentBatchId,
        if (documentBatchId != null && documentBatchId.isNotEmpty)
          'document_batch_id': documentBatchId
        else if (useDefaultBatch)
          'use_default_batch': true
        else if (documentTemplateIds.isNotEmpty)
          'document_template_ids': documentTemplateIds
        else if (documentTemplateId != null && documentTemplateId.isNotEmpty)
          'document_template_id': documentTemplateId,
        if (splitOutput != null) 'split_output': splitOutput,
        if (includeGeometryPreview != null)
          'include_geometry_preview': includeGeometryPreview,
        if (includeGeometryWarnings != null)
          'include_geometry_warnings': includeGeometryWarnings,
        if (includeSchematicPreview != null)
          'include_schematic_preview': includeSchematicPreview,
        if (geometryPreviewOnly) 'geometry_preview_only': true,
      },
    );
    return BackgroundOperationResult.fromJson(response);
  }

  Future<QuoteStatusTransitions> fetchQuoteStatusTransitions(
    String quoteId,
  ) async {
    final response = await _client.getJson(
      '/api/internal/calculator/quote-status',
      query: {'quote_id': quoteId},
    );
    return QuoteStatusTransitions.fromJson(response);
  }

  Future<QuoteStatusChangeResult> changeQuoteStatus(
    String quoteId,
    String targetStatus,
  ) async {
    final response = await _client.postJson(
      '/api/internal/calculator/quote-status',
      body: {
        'quote_id': quoteId,
        'target_status': targetStatus,
      },
    );
    return QuoteStatusChangeResult.fromJson(response);
  }

  Future<QuoteSubmitPreview> fetchQuoteSubmitPreview(
    String quoteId, {
    required String operation,
    QuoteDeliveryChoice delivery = const QuoteDeliveryChoice(),
    bool includeEmailPreview = false,
  }) async {
    final response = await _client.getJson(
      '/api/internal/calculator/submit',
      query: {
        'quote_id': quoteId,
        'operation': operation,
        if (includeEmailPreview) 'include_email_preview': 'true',
        for (final entry in delivery.toJson().entries) entry.key: entry.value is List ? jsonEncode(entry.value) : '${entry.value}',
      },
    );
    return QuoteSubmitPreview.fromJson(response);
  }

  Future<QuoteSubmitResult> submitQuoteEmail(
    String quoteId, {
    required String operation,
    QuoteDeliveryChoice delivery = const QuoteDeliveryChoice(),
  }) async {
    final response = await _client.postJson(
      '/api/internal/calculator/submit',
      body: {
        'quote_id': quoteId,
        'operation': operation,
        ...delivery.toJson(),
      },
    );
    return QuoteSubmitResult.fromJson(response);
  }

  Future<Map<String, dynamic>> previewIntegrationBatch(String quoteId, {String? batchId, QuoteDeliveryChoice delivery = const QuoteDeliveryChoice(), bool includeEmailPreview = false}) =>
      _client.getJson('/api/internal/calculator/integration-batch', query: {
        'quote_id': quoteId,
        if (batchId != null) 'integration_batch_id': batchId,
        if (includeEmailPreview) 'include_email_preview': 'true',
        for (final entry in delivery.toJson().entries) entry.key: entry.value is List ? jsonEncode(entry.value) : '${entry.value}',
      });

  Future<QuoteIntegrationResult> submitIntegrationBatch(
    String quoteId,
    String batchId,
    String version, {
    QuoteDeliveryChoice delivery = const QuoteDeliveryChoice(),
  }) async {
    final response = await _client.postJson('/api/internal/calculator/integration-batch', body: {
      'quote_id': quoteId,
      'integration_batch_id': batchId,
      'batch_version': version,
      ...delivery.toJson(),
    });
    return QuoteIntegrationResult.fromJson(response);
  }

  Future<QuoteIntegrationOverview> fetchQuoteIntegrations(
    String quoteId,
  ) async {
    final response = await _client.getJson(
      '/api/internal/calculator/integrations',
      query: {'quote_id': quoteId},
    );
    return QuoteIntegrationOverview.fromJson(response);
  }

  Future<QuoteIntegrationResult> runQuoteIntegration(
    String quoteId,
    String operation,
  ) async {
    final response = await _client.postJson(
      '/api/internal/calculator/integrations',
      body: {'quote_id': quoteId, 'operation': operation},
    );
    return QuoteIntegrationResult.fromJson(response);
  }

  Future<Map<String, dynamic>> fetchCustomerSyncStatus(String organizationId) =>
      _client.getJson('/api/internal/calculator/customer-sync', query: {'organization_id': organizationId});

  Future<Map<String, dynamic>> runCustomerSync(String organizationId) =>
      _client.postJson('/api/internal/calculator/customer-sync', body: {'organization_id': organizationId});

  Future<Map<String, dynamic>> runStepIntegrations({
    required String step,
    String? templateId,
    String? organizationId,
  }) =>
      _client.postJson('/api/internal/calculator/step-integrations', body: {
        'step': step,
        if (templateId != null && templateId.isNotEmpty) 'template_id': templateId,
        if (organizationId != null && organizationId.isNotEmpty) 'organization_id': organizationId,
      });

  // Server roof isometry (system setting geometry_preview.calculator.roof_renderer = server): PNGs of a calculation
  // result by name (geometry_roof for the preview, geometry_small for document templates). Only the parts the
  // renderer reads are sent.
  Future<Map<String, Uint8List>> renderRoofPreviewImages(
    Map<String, dynamic> calculation, {
    List<String> views = const ['geometry_roof'],
    int? scale,
  }) async {
    final response = await _client.postJson(
      '/api/internal/calculator/roof-preview-image',
      body: {
        'calculation': _rendererCalculation(calculation),
        'views': views,
        if (scale != null) 'scale': scale,
      },
    );
    final previews = response['previews'];
    return {
      if (previews is Map)
        for (final entry in previews.entries)
          if (entry.value is String) '${entry.key}': base64Decode(entry.value as String),
    };
  }

  // The parts of a calculation result the GLB renderer reads, to keep the request small.
  static Map<String, dynamic> _rendererCalculation(Map<String, dynamic> calculation) {
    final trace = calculation['trace'];
    return {
      for (final key in const [
        'input', 'sources', 'weights', 'effectiveSetBom', 'effective_set_bom', 'manualBom', 'manual_bom',
        'glassLines', 'glass_lines',
      ])
        if (calculation[key] != null) key: calculation[key],
      'trace': [
        if (trace is List)
          for (final step in trace)
            if (step is Map && step['step'] == 'roof_geometry_engine') step,
      ],
    };
  }

  /// GLB of a calculation not saved as a quote, drawn by the GLB renderer and returned inline (glb_base64), not
  /// stored in the Media Library.
  Future<Map<String, dynamic>> renderCalculationGlb(Map<String, dynamic> calculation) => _client.postJson(
        '/api/internal/calculator/calculation-glb',
        body: {'calculation': _rendererCalculation(calculation)},
      );

  Future<Map<String, dynamic>> generateGlb(String quoteId) {
    return _client.postJson(
      '/api/internal/calculator/glb',
      body: {'quote_id': quoteId},
    );
  }

  Future<Map<String, dynamic>> fetchQuoteModelShare(String quoteId) =>
      _client.getJson('/api/internal/calculator/quotes/$quoteId/model-share');

  Future<void> revokeQuoteModelShare(String quoteId) =>
      _client.delete('/api/internal/calculator/quotes/$quoteId/model-share');

  Future<QuoteIntegrationJob?> waitForBackgroundJob(
    String quoteId,
    String jobId, {
    Duration timeout = const Duration(minutes: 10),
    bool Function()? shouldContinue,
    void Function(QuoteIntegrationJob job)? onProgress,
  }) async {
    final deadline = DateTime.now().add(timeout);
    final release = jobUpdates.watchQuote(quoteId, waiting: true);
    try {
      while (DateTime.now().isBefore(deadline)) {
        if (jobUpdates.disposed || (shouldContinue != null && !shouldContinue())) {
          return null;
        }
        final revision = jobUpdates.revision(quoteId);
        final response = await _client.getJson(
          '/api/internal/calculator/integration-job',
          query: {'quote_id': quoteId, 'job_id': jobId},
        );
        final job = QuoteIntegrationJob.fromJson(response);
        onProgress?.call(job);
        if (job.statusCode == 'succeeded' ||
            job.statusCode == 'failed' ||
            job.statusCode == 'cancelled') {
          return job;
        }
        final remaining = deadline.difference(DateTime.now());
        if (remaining.isNegative) {
          break;
        }
        await jobUpdates.waitForChange(quoteId, revision, remaining, shouldContinue: shouldContinue);
      }
      throw StateError('Background job $jobId did not finish within ${timeout.inMinutes} minutes.');
    } finally { release(); }
  }

  Future<Uint8List> fetchTemporaryPdf(String quoteId, String id) async {
    final result = await _client.getBytes('/api/internal/calculator/quotes/$quoteId/temporary-pdfs/$id');
    return result.bytes;
  }

  Future<Map<String, dynamic>> fetchMediaFileUrl(String fileId) async {
    final data = await _client.getJson('/api/admin/media-files/$fileId/url');
    for (final key in ['url', 'download_url']) {
      final value = data[key]?.toString() ?? '';
      if (value.startsWith('/')) {
        data[key] = _client.url(value);
      }
    }
    return data;
  }
}

class QuoteStatusTransitionOption {
  const QuoteStatusTransitionOption({
    required this.statusCode,
    required this.label,
  });

  factory QuoteStatusTransitionOption.fromJson(Map<String, dynamic> json) =>
      QuoteStatusTransitionOption(
        statusCode: _repoString(json['status_code'] ?? json['statusCode']),
        label: _repoString(json['label']),
      );

  final String statusCode;
  final String label;
}

class QuoteStatusTransitions {
  const QuoteStatusTransitions({
    required this.quoteId,
    required this.quoteNo,
    required this.statusCode,
    this.orderTypeCode,
    required this.transitions,
  });

  factory QuoteStatusTransitions.fromJson(Map<String, dynamic> json) =>
      QuoteStatusTransitions(
        quoteId: _repoString(json['quote_id'] ?? json['quoteId']),
        quoteNo: _repoString(json['quote_no'] ?? json['quoteNo']),
        statusCode: _repoString(json['status_code'] ?? json['statusCode']),
        orderTypeCode: _repoNullableString(json['order_type_code']),
        transitions: _repoList(json['transitions'])
            .map(QuoteStatusTransitionOption.fromJson)
            .toList(growable: false),
      );

  final String quoteId;
  final String quoteNo;
  final String statusCode;
  final String? orderTypeCode;
  final List<QuoteStatusTransitionOption> transitions;
}

class QuoteStatusChangeResult {
  const QuoteStatusChangeResult({
    required this.ok,
    required this.quoteId,
    required this.quoteNo,
    required this.previousStatusCode,
    required this.statusCode,
    required this.transitions,
    this.orderTypeCode,
  });

  factory QuoteStatusChangeResult.fromJson(Map<String, dynamic> json) =>
      QuoteStatusChangeResult(
        ok: _repoBool(json['ok']),
        quoteId: _repoString(json['quote_id'] ?? json['quoteId']),
        quoteNo: _repoString(json['quote_no'] ?? json['quoteNo']),
        previousStatusCode: _repoString(
          json['previous_status_code'] ?? json['previousStatusCode'],
        ),
        statusCode: _repoString(json['status_code'] ?? json['statusCode']),
        orderTypeCode: _repoNullableString(json['order_type_code']),
        transitions: _repoList(json['transitions'])
            .map(QuoteStatusTransitionOption.fromJson)
            .toList(growable: false),
      );

  final bool ok;
  final String quoteId;
  final String quoteNo;
  final String previousStatusCode;
  final String statusCode;
  final String? orderTypeCode;
  final List<QuoteStatusTransitionOption> transitions;
}

class QuoteSubmitIssue {
  const QuoteSubmitIssue({
    required this.code,
    required this.message,
    this.field,
  });

  factory QuoteSubmitIssue.fromJson(Map<String, dynamic> json) => QuoteSubmitIssue(
        code: _repoString(json['code']),
        message: _repoString(json['message']),
        field: _repoNullableString(json['field']),
      );

  final String code;
  final String message;
  final String? field;
}

class QuoteSubmitPreview {
  const QuoteSubmitPreview({
    required this.canSubmit,
    required this.operation,
    required this.quoteId,
    required this.quoteNo,
    required this.statusCode,
    required this.targetStatus,
    required this.statusLabel,
    required this.targetStatusLabel,
    required this.customerOrganizationName,
    required this.customerDeliveryEnabled,
    required this.to,
    required this.cc,
    required this.bcc,
    required this.senderName,
    required this.senderAddress,
    required this.subject,
    required this.attachmentMode,
    required this.recipientBatches,
    required this.emailTemplateLabels,
    required this.emailSubjects,
    required this.errors,
    required this.warnings,
    this.customerContactName,
    this.customerEmail,
    this.documentBatchName,
    this.documentBatchCode,
    this.documentCount = 0,
    this.autoOpenPdfCount = 0,
    this.emailPreviews = const [],
    this.emailPreviewImages = const {},
    this.deliveryOptions = const QuoteDeliveryOptions(),
    this.orderTypeLabel,
    this.korrekturNo = 0,
    this.b2bEmail,
    this.mailingProfile = const {}, this.mailingProfiles = const [],
    this.mailingDeliveries = const [], this.mailingSkipped = const [],
  });

  factory QuoteSubmitPreview.fromJson(Map<String, dynamic> json) {
    final quote = _repoMap(json['quote']);
    final b2b = _repoMap(json['b2b']);
    final customer = _repoMap(json['customer']);
    final sender = _repoMap(json['sender']);
    final recipients = _repoMap(json['recipients']);
    final batch = _repoMap(json['document_batch'] ?? json['documentBatch']);
    final email = _repoMap(json['email']);
    final recipientBatches = _repoMap(json['recipient_batches']);
    final emailTemplates = _repoMap(json['email_templates'] ?? json['emailTemplates']);
    String emailTemplateLabel(String key) {
      final template = _repoMap(emailTemplates[key]);
      final name = _repoString(template['name']);
      final code = _repoString(template['code']);
      if (name.isNotEmpty && code.isNotEmpty) {
        return '$name ($code)';
      }
      return name.isNotEmpty ? name : code;
    }
    List<String> emails(Object? value) => value is List
        ? value.map((entry) => _repoString(entry)).where((entry) => entry.isNotEmpty).toList(growable: false)
        : const [];
    return QuoteSubmitPreview(
      mailingProfile: _repoMap(json['mailing_profile']), mailingProfiles: _repoList(json['mailing_profiles']),
      mailingDeliveries: _repoList(json['mailing_deliveries']), mailingSkipped: _repoList(json['mailing_skipped']),
      autoOpenPdfCount: _repoIntOrNull(json['auto_open_pdf_count']) ?? 0,
      emailPreviews: _repoList(json['email_previews']),
      emailPreviewImages: _repoMap(json['email_preview_images']),
      canSubmit: _repoBool(json['can_submit'] ?? json['canSubmit']),
      operation: _repoString(json['operation']),
      quoteId: _repoString(quote['id']),
      quoteNo: _repoString(quote['quote_no'] ?? quote['quoteNo']),
      statusCode: _repoString(quote['status_code'] ?? quote['statusCode']),
      targetStatus: _repoString(quote['target_status'] ?? quote['targetStatus']),
      statusLabel: _repoNullableString(quote['status_label']) ?? _repoString(quote['status_code'] ?? quote['statusCode']),
      targetStatusLabel: _repoNullableString(quote['target_status_label'])
          ?? _repoString(quote['target_status'] ?? quote['targetStatus']),
      orderTypeLabel: _repoNullableString(quote['order_type_label']),
      korrekturNo: _repoIntOrNull(quote['korrektur_no']) ?? 0,
      // Second email of a B2B quote in the name of our customer.
      b2bEmail: b2b.isEmpty
          ? null
          : [
              'To ${_repoString(b2b['to'])}',
              'CC ${_repoString(b2b['cc'])}',
              'from ${_repoString(b2b['from_name'])}',
              _repoString(_repoMap(b2b['document_batch'])['name']),
            ].where((entry) => entry.isNotEmpty).join(' · '),
      customerOrganizationName: _repoString(customer['organization_name'] ?? customer['organizationName']),
      customerContactName: _repoNullableString(customer['contact_name'] ?? customer['contactName']),
      customerEmail: _repoNullableString(customer['email']),
      customerDeliveryEnabled: _repoBool(customer['delivery_enabled'] ?? customer['deliveryEnabled']),
      to: emails(recipients['to']),
      cc: emails(recipients['cc']),
      bcc: emails(recipients['bcc']),
      senderName: _repoString(sender['name']),
      senderAddress: _repoString(sender['address']),
      subject: _repoString(email['subject']),
      attachmentMode: _repoString(json['attachment_mode'] ?? json['attachmentMode']),
      recipientBatches: {for (final group in ['to', 'cc', 'bcc']) group: _repoMap(recipientBatches[group])},
      emailTemplateLabels: {
        'to': emailTemplateLabel('to'),
        'cc': emailTemplateLabel('cc'),
        'bcc': emailTemplateLabel('bcc'),
      },
      emailSubjects: {
        'to': _repoString(_repoMap(emailTemplates['to'])['subject']),
        'cc': _repoString(_repoMap(emailTemplates['cc'])['subject']),
        'bcc': _repoString(_repoMap(emailTemplates['bcc'])['subject']),
      },
      documentBatchName: _repoNullableString(batch['name']),
      documentBatchCode: _repoNullableString(batch['code']),
      documentCount: _repoIntOrNull(batch['document_count'] ?? batch['documentCount']) ?? 0,
      deliveryOptions: QuoteDeliveryOptions.fromJson(_repoMap(json['delivery_options'])),
      errors: _repoList(json['errors']).map(QuoteSubmitIssue.fromJson).toList(growable: false),
      warnings: _repoList(json['warnings']).map(QuoteSubmitIssue.fromJson).toList(growable: false),
    );
  }

  final bool canSubmit;
  final String operation;
  final String quoteId;
  final String quoteNo;
  final String statusCode;
  final String targetStatus;
  final String statusLabel;
  final String targetStatusLabel;
  final String? orderTypeLabel;
  final int korrekturNo;
  final String? b2bEmail;
  final Map<String, dynamic> mailingProfile;
  final List<Map<String, dynamic>> mailingProfiles, mailingDeliveries, mailingSkipped;
  final String customerOrganizationName;
  final String? customerContactName;
  final String? customerEmail;
  final bool customerDeliveryEnabled;
  final List<String> to;
  final List<String> cc;
  final List<String> bcc;
  final String senderName;
  final String senderAddress;
  final String subject;
  final String attachmentMode;
  final Map<String, Map<String, dynamic>> recipientBatches;
  final Map<String, String> emailTemplateLabels;
  final Map<String, String> emailSubjects;
  final String? documentBatchName;
  final String? documentBatchCode;
  final int documentCount;
  final int autoOpenPdfCount;
  final List<Map<String, dynamic>> emailPreviews;
  final Map<String, dynamic> emailPreviewImages;
  final List<QuoteSubmitIssue> errors;
  final List<QuoteSubmitIssue> warnings;
  final QuoteDeliveryOptions deliveryOptions;
}

// Send dialog choices: customer recipients and the preview items of the document batch (off by default).
class QuoteDeliveryChoice {
  const QuoteDeliveryChoice({
    this.excludedRecipients = const [],
    this.mailingProfileId, this.mailingProfileVersion,
    this.splitOutput,
    this.includeCustomer = true,
    this.includeGeometryPreview = false,
    this.includeSchematicPreview = false,
    this.includeModel3d,
  });

  final String? mailingProfileId, mailingProfileVersion;
  final List<String> excludedRecipients;
  final bool? splitOutput;
  final bool includeCustomer;
  final bool includeGeometryPreview;
  final bool includeSchematicPreview;
  final bool? includeModel3d;

  QuoteDeliveryChoice copyWith({List<String>? excludedRecipients, bool? splitOutput, bool? includeCustomer, bool? includeGeometryPreview, bool? includeSchematicPreview, bool? includeModel3d}) =>
      QuoteDeliveryChoice(
        excludedRecipients: excludedRecipients ?? this.excludedRecipients,
        mailingProfileId: mailingProfileId, mailingProfileVersion: mailingProfileVersion,
        splitOutput: splitOutput ?? this.splitOutput,
        includeCustomer: includeCustomer ?? this.includeCustomer,
        includeGeometryPreview: includeGeometryPreview ?? this.includeGeometryPreview,
        includeSchematicPreview: includeSchematicPreview ?? this.includeSchematicPreview,
        includeModel3d: includeModel3d ?? this.includeModel3d,
      );

  QuoteDeliveryChoice withProfile(String? id, [String? version]) => QuoteDeliveryChoice(
    excludedRecipients: excludedRecipients,
    mailingProfileId: id, mailingProfileVersion: version, splitOutput: splitOutput,
    includeCustomer: includeCustomer, includeGeometryPreview: includeGeometryPreview, includeSchematicPreview: includeSchematicPreview, includeModel3d: includeModel3d);

  Map<String, dynamic> toJson() => {
        'excluded_recipients': excludedRecipients,
        if ((mailingProfileId ?? '').isNotEmpty) 'mailing_profile_id': mailingProfileId,
        if ((mailingProfileVersion ?? '').isNotEmpty) 'mailing_profile_version': mailingProfileVersion,
        if (splitOutput != null) 'split_output': splitOutput,
        'include_customer': includeCustomer,
        'include_geometry_preview': includeGeometryPreview,
        'include_schematic_preview': includeSchematicPreview,
        if (includeModel3d != null) 'include_model_3d': includeModel3d,
      };
}

// delivery_options of the submit preview: whether the system allows external recipients (customer, B2B) and
// whether the document batch has a saved Geometry / Schematic preview.
class QuoteDeliveryOptions {
  const QuoteDeliveryOptions({
    this.recipientChoices = const [],
    this.splitOutput = false,
    this.customerAllowed = false,
    this.externalEmails = const [],
    this.geometryInBatch = false,
    this.geometryAvailable = false,
    this.schematicInBatch = false,
    this.schematicAvailable = false,
    this.model3dEnabled = false,
    this.model3dAvailable = false,
    this.model3dInclude = false,
    this.model3dReason,
  });

  factory QuoteDeliveryOptions.fromJson(Map<String, dynamic> json) {
    final geometry = _repoMap(json['geometry_preview']);
    final schematic = _repoMap(json['schematic_preview']);
    final model3d = _repoMap(json['model_3d']);
    return QuoteDeliveryOptions(
      recipientChoices: (json['recipient_choices'] is List ? json['recipient_choices'] as List : const [])
          .map(_repoMap).toList(growable: false),
      splitOutput: _repoBool(json['split_output']),
      customerAllowed: _repoBool(json['customer_allowed']),
      externalEmails: (json['external_emails'] is List ? json['external_emails'] as List : const [])
          .map(_repoString)
          .where((entry) => entry.isNotEmpty)
          .toList(growable: false),
      geometryInBatch: _repoBool(geometry['in_batch']),
      geometryAvailable: _repoBool(geometry['available']),
      schematicInBatch: _repoBool(schematic['in_batch']),
      schematicAvailable: _repoBool(schematic['available']),
      model3dEnabled: _repoBool(model3d['enabled']),
      model3dAvailable: _repoBool(model3d['available']),
      model3dInclude: _repoBool(model3d['include']),
      model3dReason: _repoNullableString(model3d['reason']),
    );
  }

  final bool splitOutput;
  final List<Map<String, dynamic>> recipientChoices;
  final bool customerAllowed;
  final List<String> externalEmails;
  final bool geometryInBatch;
  final bool geometryAvailable;
  final bool schematicInBatch;
  final bool schematicAvailable;
  final bool model3dEnabled, model3dAvailable, model3dInclude;
  final String? model3dReason;

  // Recipients as they are sent with the given choice (external addresses removed when the customer is off).
  List<String> recipients(List<String> emails, QuoteDeliveryChoice choice) {
    if (choice.includeCustomer) {
      return emails;
    }
    final external = externalEmails.map((entry) => entry.toLowerCase()).toSet();
    return emails.where((entry) => !external.contains(entry.toLowerCase())).toList(growable: false);
  }
}

class QuoteSubmitResult {
  const QuoteSubmitResult({
    required this.ok,
    required this.operation,
    required this.quoteId,
    required this.quoteNo,
    required this.statusCode,
    this.orderTypeCode,
    required this.customerDeliveryEnabled,
    required this.queued,
    required this.jobId,
    required this.jobStatusCode,
  });

  factory QuoteSubmitResult.fromJson(Map<String, dynamic> json) => QuoteSubmitResult(
        ok: _repoBool(json['ok']),
        operation: _repoString(json['operation']),
        quoteId: _repoString(json['quote_id'] ?? json['quoteId']),
        quoteNo: _repoString(json['quote_no'] ?? json['quoteNo']),
        statusCode: _repoString(json['status_code'] ?? json['statusCode']),
        orderTypeCode: _repoNullableString(json['order_type_code']),
        customerDeliveryEnabled: _repoBool(json['customer_delivery_enabled'] ?? json['customerDeliveryEnabled']),
        queued: _repoBool(json['queued']),
        jobId: _repoString(json['integration_job_id'] ?? json['job_id'] ?? json['jobId']),
        jobStatusCode: _repoString(json['job_status_code'] ?? json['jobStatusCode']),
      );

  final bool ok;
  final String operation;
  final String quoteId;
  final String quoteNo;
  final String statusCode;
  final String? orderTypeCode;
  final bool customerDeliveryEnabled;
  final bool queued;
  final String jobId;
  final String jobStatusCode;
}

class BackgroundOperationResult {
  const BackgroundOperationResult({
    required this.ok,
    required this.queued,
    required this.alreadyQueued,
    required this.jobId,
    required this.statusCode,
  });

  factory BackgroundOperationResult.fromJson(Map<String, dynamic> json) =>
      BackgroundOperationResult(
        ok: _repoBool(json['ok']),
        queued: _repoBool(json['queued']),
        alreadyQueued: _repoBool(json['already_queued'] ?? json['alreadyQueued']),
        jobId: _repoString(json['job_id'] ?? json['jobId']),
        statusCode: _repoString(json['status_code'] ?? json['statusCode']),
      );

  final bool ok;
  final bool queued;
  final bool alreadyQueued;
  final String jobId;
  final String statusCode;
}

class QuoteIntegrationJob {
  const QuoteIntegrationJob({
    required this.id,
    required this.endpointCode,
    required this.endpointName,
    required this.operationCode,
    required this.statusCode,
    required this.attemptCount,
    required this.createdAt,
    required this.externalKey,
    this.latestMessage,
    this.serverResponse,
    this.errorText,
    this.finishedAt,
    this.batchOutcome,
    this.autoOpenDocuments = const [],
  });

  factory QuoteIntegrationJob.fromJson(Map<String, dynamic> json) =>
      QuoteIntegrationJob(
        id: _repoString(json['id']),
        endpointCode: _repoString(json['endpoint_code'] ?? json['endpointCode']),
        endpointName: _repoString(json['endpoint_name'] ?? json['endpointName']),
        operationCode: _repoString(json['operation_code'] ?? json['operationCode']),
        statusCode: _repoString(json['status_code'] ?? json['statusCode']),
        attemptCount: _repoIntOrNull(json['attempt_count'] ?? json['attemptCount']) ?? 0,
        createdAt: _repoString(json['created_at'] ?? json['createdAt']),
        externalKey: _repoString(json['external_key'] ?? json['externalKey']),
        latestMessage: _repoNullableString(json['latest_message'] ?? json['latestMessage']),
        serverResponse: _repoNullableString(json['server_response'] ?? json['serverResponse']),
        errorText: _repoNullableString(json['error_text'] ?? json['errorText']),
        finishedAt: _repoNullableString(json['finished_at'] ?? json['finishedAt']),
        batchOutcome: _repoNullableString(json['batch_outcome']),
        autoOpenDocuments: _repoList(json['auto_open_documents']),
      );

  final String id;
  final String endpointCode;
  final String endpointName;
  final String operationCode;
  final String statusCode;
  final int attemptCount;
  final String createdAt;
  final String externalKey;
  final String? latestMessage;
  final String? serverResponse;
  final String? errorText;
  final String? finishedAt;
  final String? batchOutcome;
  final List<Map<String, dynamic>> autoOpenDocuments;
}

class QuoteIntegrationOverview {
  const QuoteIntegrationOverview({
    required this.reserveItems,
    required this.reserveWarnings,
    required this.reserveComplete,
    required this.commissionCanCreate,
    required this.commissionGeneratePdf,
    required this.commissionHasExistingPdf,
    required this.payloads,
    required this.jobs,
    required this.connections,
    required this.permissions,
    this.batches = const [],
    this.defaultBatch,
    this.allowedOperations = const [],
    this.canManageActions = false,
  });

  factory QuoteIntegrationOverview.fromJson(Map<String, dynamic> json) {
    final reserve = _repoMap(json['reserve']);
    final commission = _repoMap(json['commission']);
    return QuoteIntegrationOverview(
      reserveItems: _repoList(reserve['items']),
      reserveWarnings: _repoList(reserve['warnings'])
          .map((entry) => '$entry')
          .toList(growable: false),
      reserveComplete: _repoBool(reserve['complete']),
      commissionCanCreate: _repoBool(commission['can_create'], fallback: true),
      commissionGeneratePdf: _repoBool(commission['generate_pdf']),
      commissionHasExistingPdf: _repoBool(commission['has_existing_pdf']),
      payloads: _repoMap(json['payloads']),
      jobs: _repoList(json['jobs'])
          .map(QuoteIntegrationJob.fromJson)
          .toList(growable: false),
      connections: _repoList(json['connections']),
      permissions: _repoMap(json['permissions']),
      batches: _repoList(json['batches']),
      defaultBatch: json['default_batch'] is Map ? _repoMap(json['default_batch']) : null,
      allowedOperations: (json['allowed_operations'] as List? ?? const []).map((item) => '$item').toList(),
      canManageActions: _repoBool(json['can_manage_actions']),
    );
  }

  final List<Map<String, dynamic>> reserveItems;
  final List<String> reserveWarnings;
  final bool reserveComplete;
  final bool commissionCanCreate;
  final bool commissionGeneratePdf;
  final bool commissionHasExistingPdf;
  final Map<String, dynamic> payloads;
  final List<QuoteIntegrationJob> jobs;
  final List<Map<String, dynamic>> connections;
  final Map<String, dynamic> permissions;
  final List<Map<String, dynamic>> batches;
  final Map<String, dynamic>? defaultBatch;
  final List<String> allowedOperations;
  final bool canManageActions;

  Map<String, dynamic> payloadFor(String operation) =>
      _repoMap(payloads[operation]);
}

class QuoteIntegrationResult {
  const QuoteIntegrationResult({
    required this.ok,
    required this.operation,
    required this.jobId,
    required this.statusCode,
    required this.prepared,
    required this.reused,
    required this.queued,
    required this.alreadyQueued,
  });

  factory QuoteIntegrationResult.fromJson(Map<String, dynamic> json) =>
      QuoteIntegrationResult(
        ok: _repoBool(json['ok']),
        operation: _repoString(json['operation']),
        jobId: _repoString(json['job_id'] ?? json['jobId']),
        statusCode: _repoString(json['status_code'] ?? json['statusCode']),
        prepared: _repoBool(json['prepared']),
        reused: _repoBool(json['reused']),
        queued: _repoBool(json['queued']),
        alreadyQueued: _repoBool(json['already_queued'] ?? json['alreadyQueued']),
      );

  final bool ok;
  final String operation;
  final String jobId;
  final String statusCode;
  final bool prepared;
  final bool reused;
  final bool queued;
  final bool alreadyQueued;
}

class PrintDialogData {
  const PrintDialogData({
    required this.batches,
    required this.templates,
    required this.recentDocuments,
    required this.payloadPreview,
    required this.geometryPreviewSettings,
    required this.schematicPreviewSettings,
    this.defaultBatch,
  });

  factory PrintDialogData.fromJson(Map<String, dynamic> json) {
    final batches = _repoList(json['batches'])
        .map(DocumentBatchOption.fromJson)
        .toList(growable: false);
    final defaultBatchJson = _repoMap(json['default_batch'] ?? json['defaultBatch']);
    return PrintDialogData(
      batches: batches,
      defaultBatch: defaultBatchJson.isEmpty
          ? _firstOrNull(batches.where((entry) => entry.isDefault && entry.compatible && entry.items.isNotEmpty))
          : DocumentBatchOption.fromJson(defaultBatchJson),
      templates: _repoList(json['templates'])
          .map(PrintTemplateOption.fromJson)
          .where((entry) => entry.isPrintEnabled && (entry.sourceAssetFileId ?? '').isNotEmpty)
          .toList(growable: false),
      recentDocuments: _repoList(json['recent_documents'] ?? json['recentDocuments'])
          .map(GeneratedDocument.fromJson)
          .where((entry) => entry.fileId.isNotEmpty || (entry.url ?? '').isNotEmpty)
          .toList(growable: false),
      payloadPreview: _repoMap(json['payload_preview'] ?? json['payloadPreview']),
      geometryPreviewSettings: GeometryPreviewPrintSettings.fromJson(
        _repoMap(json['geometry_preview'] ?? json['geometryPreview']),
      ),
      schematicPreviewSettings: GeometryPreviewPrintSettings.fromJson(
        _repoMap(json['schematic_preview'] ?? json['schematicPreview']),
      ),
    );
  }

  final List<DocumentBatchOption> batches;
  final DocumentBatchOption? defaultBatch;
  final List<PrintTemplateOption> templates;
  final List<GeneratedDocument> recentDocuments;
  final Map<String, dynamic> payloadPreview;
  final GeometryPreviewPrintSettings geometryPreviewSettings;
  // system_settings.schematic_preview (pdf_enabled only).
  final GeometryPreviewPrintSettings schematicPreviewSettings;
}

class GeometryPreviewPrintSettings {
  const GeometryPreviewPrintSettings({
    required this.pdfEnabled,
    required this.includeWarnings,
    this.hasPreview = true,
    this.smallPreviewScale = 1,
  });

  factory GeometryPreviewPrintSettings.fromJson(Map<String, dynamic> json) {
    return GeometryPreviewPrintSettings(
      pdfEnabled: _repoBool(json['pdf_enabled'] ?? json['pdfEnabled'], fallback: true),
      includeWarnings: _repoBool(
        json['include_warnings'] ?? json['includeWarnings'],
        fallback: true,
      ),
      hasPreview: _repoBool(json['has_expanded_preview'] ?? json['has_preview'], fallback: true),
      smallPreviewScale: (_repoIntOrNull(json['small_preview_scale']) ?? 1).clamp(1, 4).toInt(),
    );
  }

  final bool pdfEnabled;
  final bool includeWarnings;
  // The quote has the preview PNG saved.
  final bool hasPreview;
  // system_settings.geometry_preview.pdf.small_preview_scale: raster scale of the small PNG for templates.
  final int smallPreviewScale;

  bool get printable => pdfEnabled && hasPreview;
}

class DocumentBatchOption {
  const DocumentBatchOption({
    required this.id,
    required this.code,
    required this.name,
    required this.outputFilename,
    required this.splitOutput,
    required this.isDefault,
    required this.compatible,
    required this.items,
    this.compatibilityError,
    this.openAfterPrint = false,
  });

  factory DocumentBatchOption.fromJson(Map<String, dynamic> json) {
    return DocumentBatchOption(
      id: _repoString(json['id']),
      code: _repoString(json['code']),
      name: _repoString(json['name'] ?? json['code']),
      outputFilename: _repoString(json['batch_output_filename'] ?? json['batchOutputFilename']),
      splitOutput: _repoBool(json['split_output'] ?? json['splitOutput']),
      openAfterPrint: _repoBool(json['open_after_print']),
      isDefault: _repoBool(json['is_default'] ?? json['isDefault']),
      compatible: _repoBool(json['compatible'], fallback: true),
      compatibilityError: _repoNullableString(json['compatibility_error'] ?? json['compatibilityError']),
      items: _repoList(json['items']).map(DocumentBatchItemOption.fromJson).toList(growable: false),
    );
  }

  final String id;
  final String code;
  final String name;
  final String outputFilename;
  final bool splitOutput;
  final bool isDefault;
  final bool openAfterPrint;
  final bool compatible;
  final String? compatibilityError;
  final List<DocumentBatchItemOption> items;

  List<String> get documentTemplateIds => items
      .map((entry) => entry.documentTemplate?.id ?? '')
      .where((id) => id.isNotEmpty)
      .toList(growable: false);

  bool get hasGeometryPreview =>
      items.any((entry) => entry.itemTypeCode == 'geometry_preview');

  bool get hasSchematicPreview =>
      items.any((entry) => entry.itemTypeCode == 'schematic_preview');

  String get displayName => isDefault ? '$name · Default' : name;
}

class DocumentBatchItemOption {
  const DocumentBatchItemOption({
    required this.id,
    required this.batchOrder,
    required this.itemTypeCode,
    this.saveToMedia = true,
    this.mediaFileId,
    this.mediaFilename,
    this.mediaMimeType,
    this.documentTemplate,
  });

  factory DocumentBatchItemOption.fromJson(Map<String, dynamic> json) {
    final templateJson = _repoMap(
      json['document_template'] ?? json['documentTemplate'],
    );
    return DocumentBatchItemOption(
      id: _repoString(json['id']),
      batchOrder: _repoIntOrNull(json['batch_order'] ?? json['batchOrder']) ?? 100,
      saveToMedia: _repoBool(json['save_to_media'], fallback: true),
      itemTypeCode: _repoString(
        json['item_type_code'] ?? json['itemTypeCode'] ?? 'document_template',
      ),
      mediaFileId: _repoNullableString(
        json['media_file_id'] ?? json['mediaFileId'],
      ),
      mediaFilename: _repoNullableString(
        json['media_filename'] ?? json['mediaFilename'],
      ),
      mediaMimeType: _repoNullableString(
        json['media_mime_type'] ?? json['mediaMimeType'],
      ),
      documentTemplate:
          templateJson.isEmpty ? null : PrintTemplateOption.fromJson(templateJson),
    );
  }

  final String id;
  final int batchOrder;
  final String itemTypeCode;
  final bool saveToMedia;
  final String? mediaFileId;
  final String? mediaFilename;
  final String? mediaMimeType;
  final PrintTemplateOption? documentTemplate;
}

class PrintTemplateOption {
  const PrintTemplateOption({
    required this.id,
    required this.code,
    required this.name,
    required this.version,
    required this.settingsJson,
    this.documentTypeCode,
    this.sourceAssetFileId,
  });

  factory PrintTemplateOption.fromJson(Map<String, dynamic> json) {
    return PrintTemplateOption(
      id: _repoString(json['id']),
      code: _repoString(json['code']),
      name: _repoString(json['name'] ?? json['code']),
      version: _repoIntOrNull(json['version']) ?? 1,
      documentTypeCode: _repoNullableString(json['document_type_code'] ?? json['documentTypeCode']),
      sourceAssetFileId: _repoNullableString(json['source_asset_file_id'] ?? json['sourceAssetFileId']),
      settingsJson: _repoMap(json['settings_json'] ?? json['settingsJson']),
    );
  }

  final String id;
  final String code;
  final String name;
  final int version;
  final String? documentTypeCode;
  final String? sourceAssetFileId;
  final Map<String, dynamic> settingsJson;

  Map<String, dynamic> get printSettings => _repoMap(settingsJson['print']);

  bool get openAfterPrint => printSettings['openAfterPrint'] == true;

  bool get isPrintEnabled {
    final value = printSettings['enabled'];
    if (value is bool) {
      return value;
    }
    if (value is String) {
      return ['true', '1', 'yes', 'y'].contains(value.trim().toLowerCase());
    }
    return false;
  }

  String get payloadSchemaCode => _repoString(
        printSettings['payloadSchemaCode'] ?? printSettings['payload_schema_code'] ?? 'calculation.v1',
      );

  String get documentTypeLabel {
    final configured = _repoNullableString(printSettings['documentTypeLabel'] ?? printSettings['document_type_label']);
    return configured ?? documentTypeCode ?? 'document';
  }

  String get displayName {
    final schemaSuffix = payloadSchemaCode.isEmpty ? '' : ' · $payloadSchemaCode';
    return '$documentTypeLabel · $name v$version$schemaSuffix';
  }
}

class GeneratedDocument {
  const GeneratedDocument({
    required this.id,
    required this.fileId,
    required this.filename,
    this.documentTypeCode,
    this.documentTemplateId,
    this.createdAt,
    this.createdByUserId,
    this.createdByName,
    this.createdByEmail,
    this.url,
    this.expiresSeconds,
  });

  factory GeneratedDocument.fromJson(Map<String, dynamic> json) {
    final wrappedDocument = _repoMap(json['document']);
    final document = wrappedDocument.isEmpty ? json : wrappedDocument;
    final file = _repoMap(json['file']);
    return GeneratedDocument(
      id: _repoString(document['id'] ?? json['id']),
      fileId: _repoString(document['file_id'] ?? document['asset_file_id'] ?? file['id'] ?? json['file_id']),
      filename: _repoString(
        file['original_filename']
            ?? document['output_filename']
            ?? document['original_filename']
            ?? json['filename']
            ?? 'document.pdf',
      ),
      documentTypeCode: _repoNullableString(document['document_type_code'] ?? json['document_type_code']),
      documentTemplateId: _repoNullableString(document['document_template_id'] ?? document['template_id'] ?? json['document_template_id']),
      createdAt: _repoNullableString(document['created_at'] ?? json['created_at']),
      createdByUserId: _repoNullableString(document['created_by'] ?? json['created_by']),
      createdByName: _repoNullableString(document['created_by_name'] ?? json['created_by_name']),
      createdByEmail: _repoNullableString(document['created_by_email'] ?? json['created_by_email']),
      url: _repoNullableString(json['file_url'] ?? json['url']),
      expiresSeconds: _repoIntOrNull(json['expires_seconds']),
    );
  }

  final String id;
  final String fileId;
  final String filename;
  final String? documentTypeCode;
  final String? documentTemplateId;
  final String? createdAt;
  final String? createdByUserId;
  final String? createdByName;
  final String? createdByEmail;
  final String? url;
  final int? expiresSeconds;

  String? get printedByLabel => createdByName ?? createdByEmail;
}

List<Map<String, dynamic>> _repoList(Object? value) {
  if (value is List) {
    return value.whereType<Map>().map((entry) => Map<String, dynamic>.from(entry)).toList(growable: false);
  }
  return const [];
}

Map<String, dynamic> _repoMap(Object? value) {
  if (value is Map) {
    return Map<String, dynamic>.from(value);
  }
  return const {};
}

String _repoString(Object? value) => value == null ? '' : '$value';

String? _repoNullableString(Object? value) {
  final text = _repoString(value).trim();
  return text.isEmpty ? null : text;
}

int? _repoIntOrNull(Object? value) {
  if (value is int) {
    return value;
  }
  if (value is num) {
    return value.toInt();
  }
  if (value is String) {
    return int.tryParse(value.trim());
  }
  return null;
}

bool _repoBool(Object? value, {bool fallback = false}) {
  if (value is bool) {
    return value;
  }
  if (value is num) {
    return value != 0;
  }
  if (value is String) {
    final normalized = value.trim().toLowerCase();
    if (['true', '1', 'yes', 'y'].contains(normalized)) {
      return true;
    }
    if (['false', '0', 'no', 'n'].contains(normalized)) {
      return false;
    }
  }
  return fallback;
}

T? _firstOrNull<T>(Iterable<T> values) {
  for (final value in values) {
    return value;
  }
  return null;
}
