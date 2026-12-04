import 'dart:convert';

class CalculatorContext {
  const CalculatorContext({
    required this.organizations,
    required this.relatedCustomers,
    this.headBranding,
    required this.productFamilies,
    required this.templates,
    required this.references,
    required this.priceModes,
    required this.defaultSteps,
    required this.optionItemTypes,
    required this.optionCatalogItems,
    required this.optionCatalogVariants,
    required this.templateSetCatalogItems,
    required this.templateSetCatalogVariants,
    required this.additionalHandlingByParentItemId,
    this.customPaintCatalogItem,
    this.additionalDiscountAvailable = true,
    this.previewDefaultView = 'geometry',
    this.previewRoofRenderer = 'ui',
    this.loadedCatalogWarnings = const [],
  });

  factory CalculatorContext.fromJson(Map<String, dynamic> json) {
    final customPaintCatalogItem = json['customPaintCatalogItem'] is Map
        ? CalculatorCatalogItemOption.fromJson(Map<String, dynamic>.from(json['customPaintCatalogItem'] as Map))
        : null;
    final optionCatalogItems = _list(json['optionCatalogItems'])
        .map(CalculatorCatalogItemOption.fromJson)
        .toList();
    if (customPaintCatalogItem != null
        && !optionCatalogItems.any((item) => item.id == customPaintCatalogItem.id)) {
      optionCatalogItems.add(customPaintCatalogItem);
    }

    return CalculatorContext(
      organizations: _list(json['organizations']).map(CalculatorOption.fromJson).toList(),
      relatedCustomers: _list(json['relatedCustomers'] ?? json['related_customers']).map(CalculatorOption.fromJson).toList(),
      headBranding: (json['headBranding'] ?? json['head_branding']) is Map
          ? CalculatorBranding.fromJson(Map<String, dynamic>.from((json['headBranding'] ?? json['head_branding']) as Map))
          : null,
      productFamilies: _list(json['productFamilies']).map(CalculatorOption.fromJson).toList(),
      templates: _list(json['templates']).map(CalculatorTemplateOption.fromJson).toList(),
      references: _references(json['references']),
      priceModes: _list(json['priceModes']).map(CalculatorOption.fromJson).toList(),
      defaultSteps: (json['defaultSteps'] as List? ?? const [])
          .map((entry) => '$entry')
          .toList(),
      optionItemTypes: _list(json['optionItemTypes']).map(CalculatorOption.fromJson).toList(),
      optionCatalogItems: optionCatalogItems,
      optionCatalogVariants: _list(json['optionCatalogVariants']).map(CalculatorCatalogVariantOption.fromJson).toList(),
      templateSetCatalogItems: _list(json['templateSetCatalogItems']).map(CalculatorCatalogItemOption.fromJson).toList(),
      templateSetCatalogVariants: _list(json['templateSetCatalogVariants']).map(CalculatorCatalogVariantOption.fromJson).toList(),
      additionalHandlingByParentItemId: _additionalHandlingMap(json['additionalHandlingByParentItemId']),
      customPaintCatalogItem: customPaintCatalogItem,
      additionalDiscountAvailable: json['additionalDiscountAvailable'] is bool
          ? json['additionalDiscountAvailable'] as bool
          : true,
      previewDefaultView: '${json['previewDefaultView'] ?? 'geometry'}',
      previewRoofRenderer: '${json['previewRoofRenderer'] ?? 'ui'}',
    );
  }

  final List<CalculatorOption> organizations;
  final List<CalculatorOption> relatedCustomers;
  final CalculatorBranding? headBranding;
  final List<CalculatorOption> productFamilies;
  final List<CalculatorTemplateOption> templates;
  final Map<String, List<CalculatorOption>> references;
  final List<CalculatorOption> priceModes;
  final List<String> defaultSteps;
  final List<CalculatorOption> optionItemTypes;
  final List<CalculatorCatalogItemOption> optionCatalogItems;
  final List<CalculatorCatalogVariantOption> optionCatalogVariants;
  final List<CalculatorCatalogItemOption> templateSetCatalogItems;
  final List<CalculatorCatalogVariantOption> templateSetCatalogVariants;
  final Map<String, List<CalculatorAdditionalHandlingOption>> additionalHandlingByParentItemId;
  final CalculatorCatalogItemOption? customPaintCatalogItem;
  final bool additionalDiscountAvailable;
  // System setting geometry_preview.calculator.default_view: geometry | schematic | model_3d.
  final String previewDefaultView;
  // System setting geometry_preview.calculator.roof_renderer: ui (Flutter drawing) | server (server roof isometry).
  final String previewRoofRenderer;
  final List<Map<String, dynamic>> loadedCatalogWarnings;

  List<CalculatorCatalogItemOption> templateSetCatalogItemsFor(String? templateId) {
    final normalizedTemplateId = templateId?.trim() ?? '';
    if (normalizedTemplateId.isEmpty) return const [];
    return templateSetCatalogItems.where((item) {
      if (!item.isSelectable) return false;
      final rawTemplateIds = item.raw['template_ids'];
      if (rawTemplateIds is! List) return false;
      return rawTemplateIds.any((value) => '$value' == normalizedTemplateId);
    }).toList(growable: false);
  }

  CalculatorContext withRestoredCatalog({
    required List<CalculatorCatalogItemOption> catalogItems,
    required List<CalculatorCatalogVariantOption> catalogVariants,
    required List<Map<String, dynamic>> warnings,
  }) {
    List<T> mergeById<T>(List<T> current, List<T> restored, String Function(T) idOf) {
      final merged = <T>[...current];
      final knownIds = current.map(idOf).toSet();
      for (final entry in restored) {
        if (knownIds.add(idOf(entry))) merged.add(entry);
      }
      return merged;
    }

    return CalculatorContext(
      organizations: organizations,
      relatedCustomers: relatedCustomers,
      headBranding: headBranding,
      productFamilies: productFamilies,
      templates: templates,
      references: references,
      priceModes: priceModes,
      defaultSteps: defaultSteps,
      optionItemTypes: optionItemTypes,
      optionCatalogItems: mergeById(optionCatalogItems, catalogItems, (entry) => entry.id),
      optionCatalogVariants: mergeById(optionCatalogVariants, catalogVariants, (entry) => entry.id),
      templateSetCatalogItems: templateSetCatalogItems,
      templateSetCatalogVariants: templateSetCatalogVariants,
      additionalHandlingByParentItemId: additionalHandlingByParentItemId,
      customPaintCatalogItem: customPaintCatalogItem,
      additionalDiscountAvailable: additionalDiscountAvailable,
      previewDefaultView: previewDefaultView,
      previewRoofRenderer: previewRoofRenderer,
      loadedCatalogWarnings: warnings,
    );
  }

  CalculatorBuyerContact buyerContactFor(CalculatorDraft draft) {
    CalculatorOption? option;
    final relatedId = draft.relatedCustomerId?.trim() ?? '';
    if (relatedId.isNotEmpty) {
      option = relatedCustomers.where((entry) => entry.id == relatedId).firstOrNull;
    }
    final organizationId = draft.organizationId?.trim() ?? '';
    option ??= organizations.where((entry) => entry.id == organizationId).firstOrNull;
    if (option == null) return const CalculatorBuyerContact();
    final raw = option.raw;
    String? text(Object? value) {
      final normalized = value == null ? '' : '$value'.trim();
      return normalized.isEmpty ? null : normalized;
    }
    return CalculatorBuyerContact(
      customerNumber: text(raw['customer_number']),
      organizationName: text(raw['legal_name']) ?? text(raw['display_name']) ?? option.label,
      contactName: text(raw['configurator_contact_full_name']),
      email: text(raw['configurator_contact_email']),
      phone: text(raw['configurator_contact_phone']),
    );
  }

  List<CalculatorOption> relatedCustomersFor(String? parentOrganizationId) {
    if (parentOrganizationId == null || parentOrganizationId.isEmpty) return const [];
    return relatedCustomers
        .where((entry) => '${entry.raw['parent_organization_id'] ?? ''}' == parentOrganizationId)
        .toList(growable: false);
  }
}


class CalculatorBuyerContact {
  const CalculatorBuyerContact({
    this.customerNumber,
    this.organizationName,
    this.contactName,
    this.email,
    this.phone,
  });

  final String? customerNumber;
  final String? organizationName;
  final String? contactName;
  final String? email;
  final String? phone;

  bool get hasOrganization => (organizationName ?? '').isNotEmpty;
  bool get hasContact => [contactName, email, phone].any((value) => (value ?? '').isNotEmpty);
}


class CalculatorBranding {
  const CalculatorBranding({
    this.brandingId,
    this.organizationId,
    this.organizationShortName,
    this.brandName,
    this.logoFileId,
    this.logoFilename,
    this.engravingText,
  });

  factory CalculatorBranding.fromJson(Map<String, dynamic> json) {
    return CalculatorBranding(
      brandingId: _nullableString(json['branding_id'] ?? json['id']),
      organizationId: _nullableString(
        json['organization_id'] ?? json['branding_organization_id'] ?? json['child_organization_id'],
      ),
      organizationShortName: _nullableString(
        json['organization_short_name'] ?? json['short_name'] ?? json['display_name'] ?? json['legal_name'],
      ),
      brandName: _nullableString(json['branding_brand_name'] ?? json['brand_name']),
      logoFileId: _nullableString(json['branding_logo_file_id'] ?? json['logo_file_id']),
      logoFilename: _nullableString(json['branding_logo_filename'] ?? json['logo_filename'] ?? json['logo_original_filename']),
      engravingText: _nullableString(json['branding_engraving_text'] ?? json['engraving_text']),
    );
  }

  final String? brandingId;
  final String? organizationId;
  final String? organizationShortName;
  final String? brandName;
  final String? logoFileId;
  final String? logoFilename;
  final String? engravingText;

  bool get hasLogo => logoFileId != null && logoFileId!.isNotEmpty;

  String get shortLabel {
    final raw = organizationShortName ?? brandName ?? '';
    final value = raw.trim();
    return value.isEmpty ? 'Logo' : value;
  }

  Map<String, dynamic> toCalculationJson({
    required String sourceCode,
    bool engravingEnabled = false,
  }) {
    return {
      'source_code': sourceCode,
      if (brandingId != null && brandingId!.isNotEmpty) 'branding_id': brandingId,
      if (organizationId != null && organizationId!.isNotEmpty) 'organization_id': organizationId,
      if (organizationShortName != null && organizationShortName!.isNotEmpty) 'organization_short_name': organizationShortName,
      if (brandName != null && brandName!.isNotEmpty) 'brand_name': brandName,
      if (logoFileId != null && logoFileId!.isNotEmpty) 'logo_file_id': logoFileId,
      if (logoFilename != null && logoFilename!.isNotEmpty) 'logo_filename': logoFilename,
      if (engravingText != null && engravingText!.isNotEmpty) 'engraving_text': engravingText,
      'engraving_enabled': engravingEnabled,
    };
  }
}

class CalculatorOption {
  const CalculatorOption({
    required this.id,
    required this.code,
    required this.label,
    this.raw = const {},
  });

  factory CalculatorOption.fromJson(Map<String, dynamic> json) {
    return CalculatorOption(
      id: _string(json['id'] ?? json['code']),
      code: _string(json['code'] ?? json['id']),
      label: _string(json['label'] ?? json['name'] ?? json['display_name'] ?? json['legal_name'] ?? json['code'] ?? json['id']),
      raw: json,
    );
  }

  final String id;
  final String code;
  final String label;
  final Map<String, dynamic> raw;
}

class CalculatorTemplateOption {
  const CalculatorTemplateOption({
    required this.id,
    required this.code,
    required this.name,
    required this.productFamilyId,
    required this.productFamilyCode,
    required this.productFamilyName,
    this.defaultValues = const {},
    this.uiSchema = const {},
    this.parametersModuleId,
    this.parametersModuleData = const {},
    this.roofParameters = const {},
    this.roofParameterMissingKeys = const [],
  });

  factory CalculatorTemplateOption.fromJson(Map<String, dynamic> json) {
    return CalculatorTemplateOption(
      id: _string(json['id']),
      code: _string(json['code']),
      name: _string(json['name']),
      productFamilyId: _string(json['product_family_id']),
      productFamilyCode: _string(json['product_family_code']),
      productFamilyName: _string(json['product_family_name']),
      defaultValues: {
        ..._map(json['default_values_json']),
        if (json.containsKey('geometry_preview_media_file_id'))
          'geometry_preview_media_file_id': json['geometry_preview_media_file_id'],
        if (json.containsKey('geometry_preview_image_enabled'))
          'geometry_preview_image_enabled': json['geometry_preview_image_enabled'],
        if (json.containsKey('geometry_preview_is_roof'))
          'geometry_preview_is_roof': json['geometry_preview_is_roof'],
      },
      uiSchema: _map(json['ui_schema_json']),
      parametersModuleId: _nullableString(json['parameters_module_id']),
      parametersModuleData: _map(json['parameters_module_data_json']),
      roofParameters: _map(json['roof_parameters_json']),
      roofParameterMissingKeys: (json['roof_parameter_missing_keys'] as List? ?? const [])
          .map((entry) => '$entry')
          .where((entry) => entry.trim().isNotEmpty)
          .toList(growable: false),
    );
  }

  final String id;
  final String code;
  final String name;
  final String productFamilyId;
  final String productFamilyCode;
  final String productFamilyName;
  final Map<String, dynamic> defaultValues;
  final Map<String, dynamic> uiSchema;
  final String? parametersModuleId;
  final Map<String, dynamic> parametersModuleData;
  final Map<String, dynamic> roofParameters;
  final List<String> roofParameterMissingKeys;

  String? get geometryPreviewMediaFileId =>
      _nullableString(defaultValues['geometry_preview_media_file_id']);

  bool get geometryPreviewImageEnabled =>
      defaultValues['geometry_preview_image_enabled'] == true;

  bool get geometryPreviewIsRoof =>
      defaultValues['geometry_preview_is_roof'] is bool
          ? defaultValues['geometry_preview_is_roof'] as bool
          : code.trim().toLowerCase() != 'einzelteile';

  bool get hasCompleteRoofParameters => parametersModuleId != null && roofParameterMissingKeys.isEmpty && roofParameters.isNotEmpty;

  int? get defaultHeightMm => _intOrNull(
        defaultValues['default_height'] ?? defaultValues['defaultHeight'] ??
            roofParameters['postLengthMm'] ?? roofParameters['post_length_mm'],
      );

  String get statiktragerLengthCalculationDefaultMethod {
    final moduleParameters = _map(
      parametersModuleData['tds_glass_params'] ??
          parametersModuleData['tdsGlassParams'],
    );
    final value = _string(
      roofParameters['statiktragerLengthCalculationDefaultMethod'] ??
          roofParameters['statiktrager_length_calculation_default_method'] ??
          moduleParameters['statiktragerLengthCalculationDefaultMethod'] ??
          moduleParameters['statiktrager_length_calculation_default_method'] ??
          roofParameters['statiktragerLengthCalculationMethod'] ??
          roofParameters['statiktrager_length_calculation_method'] ??
          moduleParameters['statiktragerLengthCalculationMethod'] ??
          moduleParameters['statiktrager_length_calculation_method'],
    );
    return const {'legacy_rounded', 'shortest_sku', 'installed_length'}.contains(value)
        ? value
        : 'legacy_rounded';
  }

  List<CalculatorOption> get statiktragerLengthCalculationMethods {
    final moduleParameters = _map(
      parametersModuleData['tds_glass_params'] ??
          parametersModuleData['tdsGlassParams'],
    );
    final raw = roofParameters['statiktragerLengthCalculationMethods'] ??
        roofParameters['statiktrager_length_calculation_methods'] ??
        moduleParameters['statiktragerLengthCalculationMethods'] ??
        moduleParameters['statiktrager_length_calculation_methods'];
    final configured = _list(raw)
        .map(CalculatorOption.fromJson)
        .where((entry) => const {
              'legacy_rounded',
              'shortest_sku',
              'installed_length',
            }.contains(entry.code))
        .toList(growable: false);
    if (configured.isNotEmpty) return configured;
    return const [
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
    ];
  }

  List<String> get manualSetContentArticleNos {
    final moduleParameters = _map(
      parametersModuleData['tds_glass_params'] ??
          parametersModuleData['tdsGlassParams'],
    );
    return _stringList(
      roofParameters['manualSetContentArticleNos'] ??
          roofParameters['manual_set_content_article_nos'] ??
          moduleParameters['manualSetContentArticleNos'] ??
          moduleParameters['manual_set_content_article_nos'],
    );
  }

  bool get wallGutterBlendeLegacyRulesEnabledDefault {
    final moduleParameters = _map(
      parametersModuleData['tds_glass_params'] ??
          parametersModuleData['tdsGlassParams'],
    );
    return _boolValue(
      roofParameters['wallGutterBlendeLegacyRulesEnabledDefault'] ??
          roofParameters['wall_gutter_blende_legacy_rules_enabled_default'] ??
          moduleParameters['wallGutterBlendeLegacyRulesEnabledDefault'] ??
          moduleParameters['wall_gutter_blende_legacy_rules_enabled_default'],
      false,
    );
  }

  int? get defaultMaxGlassFieldWidthMm => _intOrNull(
        roofParameters['defaultMaxGlassFieldWidthMm'] ?? roofParameters['default_max_glass_field_width_mm'],
      );

  int get minRoofAngleDeg => _intOrNull(
        roofParameters['minRoofAngleDeg'] ?? roofParameters['min_roof_angle_deg'],
      ) ?? 2;

  int get maxRoofAngleDeg => _intOrNull(
        roofParameters['maxRoofAngleDeg'] ?? roofParameters['max_roof_angle_deg'],
      ) ?? 14;

  Map<int, int> get glassMaxFieldWidthByThicknessMm {
    final raw = roofParameters['glassMaxFieldWidthByThicknessMm']
        ?? roofParameters['glass_max_field_width_by_thickness_mm'];
    if (raw is! Map) return const {8: 750, 10: 980};
    final resolved = <int, int>{8: 750, 10: 980};
    for (final entry in raw.entries) {
      final thickness = int.tryParse('${entry.key}'.trim());
      final width = _intOrNull(entry.value);
      if (thickness != null && width != null && thickness > 0 && width > 0) {
        resolved[thickness] = width;
      }
    }
    return resolved;
  }

  int maxGlassFieldWidthFor(String? coveringCode) {
    final match = RegExp(r'(\d+(?:[.,]\d+)?)').firstMatch(coveringCode ?? '');
    final thickness = match == null
        ? null
        : double.tryParse(match.group(1)!.replaceAll(',', '.'))?.round();
    return glassMaxFieldWidthByThicknessMm[thickness]
        ?? defaultMaxGlassFieldWidthMm
        ?? 750;
  }
}

class CalculatorCatalogItemOption {
  const CalculatorCatalogItemOption({
    required this.id,
    required this.itemTypeCode,
    required this.baseCode,
    required this.name,
    this.profileNo,
    this.shortName,
    this.measureTypeCode,
    this.packageUnitCode,
    this.packageContentQty,
    this.packageContentUnitCode,
    this.defaultSalesUnitCode,
    this.allowedSalesUnitCodes = const [],
    this.saleRoundingCode,
    this.priceBasisUnitCode,
    this.defaultLengthMm,
    this.defaultColorCode,
    this.mediaFileId,
    this.mediaLargeFileId,
    this.mediaKind,
    this.raw = const {},
  });

  factory CalculatorCatalogItemOption.fromJson(Map<String, dynamic> json) {
    return CalculatorCatalogItemOption(
      id: _string(json['id']),
      itemTypeCode: _string(json['item_type_code']),
      baseCode: _string(json['base_code']),
      name: _string(json['name']),
      profileNo: _nullableString(json['profile_no']),
      shortName: _nullableString(json['short_name']),
      measureTypeCode: _nullableString(json['measure_type_code']),
      packageUnitCode: _nullableString(json['package_unit_code']),
      packageContentQty: _numOrNull(json['package_content_qty']),
      packageContentUnitCode: _nullableString(json['package_content_unit_code']),
      defaultSalesUnitCode: _nullableString(json['default_sales_unit_code']),
      allowedSalesUnitCodes: _stringList(json['allowed_sales_unit_codes']),
      saleRoundingCode: _nullableString(json['sale_rounding_code']),
      priceBasisUnitCode: _nullableString(json['price_basis_unit_code']),
      defaultLengthMm: _lengthOrNull(json['default_length_mm']),
      defaultColorCode: _nullableString(json['default_color_code']),
      mediaFileId: _nullableString(json['media_file_id'] ?? json['primary_media_file_id'] ?? json['catalog_media_file_id']),
      mediaLargeFileId: _nullableString(json['media_large_file_id'] ?? json['large_media_file_id']),
      mediaKind: _nullableString(json['media_kind']),
      raw: json,
    );
  }

  final String id;
  final String itemTypeCode;
  final String baseCode;
  final String name;
  final String? profileNo;
  final String? shortName;
  final String? measureTypeCode;
  final String? packageUnitCode;
  final num? packageContentQty;
  final String? packageContentUnitCode;
  final String? defaultSalesUnitCode;
  final List<String> allowedSalesUnitCodes;
  final String? saleRoundingCode;
  final String? priceBasisUnitCode;
  final int? defaultLengthMm;
  final String? defaultColorCode;
  final String? mediaFileId;
  final String? mediaLargeFileId;
  final String? mediaKind;
  final Map<String, dynamic> raw;

  bool get isActive => _boolValue(raw['is_active'], true);
  bool get isRestoredOnly => _boolValue(raw['restored_only'], false);
  bool get isSelectable => isActive && !isRestoredOnly;

  String get displayName {
    final code = baseCode.isEmpty ? null : baseCode;
    return [code, name].whereType<String>().where((entry) => entry.isNotEmpty).join(' · ');
  }
}

class CalculatorCatalogVariantOption {
  const CalculatorCatalogVariantOption({
    required this.id,
    required this.catalogItemId,
    required this.variantSku,
    this.articleNo,
    this.profileNo,
    this.colorCode,
    this.colorName,
    this.lengthMm,
    this.glassTypeCode,
    this.coatingTypeCode,
    this.systemCode,
    this.systemName,
    this.packageUnitCode,
    this.packageContentQty,
    this.packageContentUnitCode,
    this.defaultSalesUnitCode,
    this.allowedSalesUnitCodes = const [],
    this.saleRoundingCode,
    this.priceBasisUnitCode,
    this.imageFileId,
    this.imageLargeFileId,
    this.raw = const {},
  });

  factory CalculatorCatalogVariantOption.fromJson(Map<String, dynamic> json) {
    return CalculatorCatalogVariantOption(
      id: _string(json['id']),
      catalogItemId: _string(json['catalog_item_id']),
      variantSku: _string(json['variant_sku']),
      articleNo: _nullableString(json['article_no']),
      profileNo: _nullableString(json['profile_no']),
      colorCode: _nullableString(json['color_code']),
      colorName: _nullableString(json['color_name']),
      lengthMm: _lengthOrNull(json['length_mm'] ?? json['default_length_mm']),
      glassTypeCode: _nullableString(json['glass_type_code']),
      coatingTypeCode: _nullableString(json['coating_type_code']),
      systemCode: _nullableString(json['system_code']),
      systemName: _nullableString(json['system_name']),
      packageUnitCode: _nullableString(json['package_unit_code']),
      packageContentQty: _numOrNull(json['package_content_qty']),
      packageContentUnitCode: _nullableString(json['package_content_unit_code']),
      defaultSalesUnitCode: _nullableString(json['default_sales_unit_code']),
      allowedSalesUnitCodes: _stringList(json['allowed_sales_unit_codes']),
      saleRoundingCode: _nullableString(json['sale_rounding_code']),
      priceBasisUnitCode: _nullableString(json['price_basis_unit_code']),
      imageFileId: _nullableString(json['image_file_id']),
      imageLargeFileId: _nullableString(json['image_large_file_id'] ?? json['large_image_file_id']),
      raw: json,
    );
  }

  final String id;
  final String catalogItemId;
  final String variantSku;
  final String? articleNo;
  final String? profileNo;
  final String? colorCode;
  final String? colorName;
  final int? lengthMm;
  final String? glassTypeCode;
  final String? coatingTypeCode;
  final String? systemCode;
  final String? systemName;
  final String? packageUnitCode;
  final num? packageContentQty;
  final String? packageContentUnitCode;
  final String? defaultSalesUnitCode;
  final List<String> allowedSalesUnitCodes;
  final String? saleRoundingCode;
  final String? priceBasisUnitCode;
  final String? imageFileId;
  final String? imageLargeFileId;
  final Map<String, dynamic> raw;

  bool get isActive => _boolValue(raw['is_active'], true);
  bool get parentItemIsActive => _boolValue(raw['parent_item_is_active'], true);
  bool get isRestoredOnly => _boolValue(raw['restored_only'], false);
  bool get isSelectable => isActive && parentItemIsActive && !isRestoredOnly;

  String get displayName {
    final parts = [
      if (profileNo != null && profileNo!.isNotEmpty) profileNo,
      if (variantSku.isNotEmpty) variantSku,
      if (articleNo != null &&
          articleNo!.isNotEmpty &&
          articleNo!.trim() != variantSku.trim())
        articleNo,
      if (colorName != null && colorName!.isNotEmpty) colorName,
      if (lengthMm != null) '$lengthMm mm',
    ];
    return parts.join(' · ');
  }
}


class CalculatorAdditionalHandlingOption {
  const CalculatorAdditionalHandlingOption({
    required this.parentCatalogItemId,
    required this.catalogItemId,
    required this.name,
    this.itemTypeCode,
    this.baseCode,
    this.profileNo,
    this.unitCode,
    this.maxQuantity = 1,
    this.unitPrice,
    this.sortOrder = 100,
    this.raw = const {},
  });

  factory CalculatorAdditionalHandlingOption.fromJson(Map<String, dynamic> json) {
    return CalculatorAdditionalHandlingOption(
      parentCatalogItemId: _string(json['parent_catalog_item_id']),
      catalogItemId: _string(json['catalog_item_id']),
      itemTypeCode: _nullableString(json['item_type_code']),
      baseCode: _nullableString(json['base_code']),
      profileNo: _nullableString(json['profile_no']),
      name: _string(json['name']),
      unitCode: _nullableString(json['unit_code']),
      maxQuantity: _numOrDefault(json['max_quantity'], 1),
      unitPrice: _numOrNull(json['unit_price']),
      sortOrder: _intOrNull(json['sort_order']) ?? 100,
      raw: json,
    );
  }

  final String parentCatalogItemId;
  final String catalogItemId;
  final String? itemTypeCode;
  final String? baseCode;
  final String? profileNo;
  final String name;
  final String? unitCode;
  final num maxQuantity;
  final num? unitPrice;
  final int sortOrder;
  final Map<String, dynamic> raw;

  bool get isCoating => baseCode?.trim().toUpperCase() == 'ZLK';
  bool get isCutting => baseCode?.trim().toUpperCase() == 'PZSO';
  /// GZO: rectangular glass cut into pieces (quantity × length × width), like PZSO; also of a whole plate.
  bool get isGlassCutting => baseCode?.trim().toUpperCase() == 'GZO';
  /// SRGH: slanted glass cut, entered as L2 / L3 like the legacy VSG Schräg sheets; sets Schräg 1 / 2.
  bool get isGlassSchraegCutting => baseCode?.trim().toUpperCase() == 'SRGH';

  String get displayName {
    final parts = [
      if (baseCode != null && baseCode!.isNotEmpty) baseCode,
      if (profileNo != null && profileNo!.isNotEmpty) profileNo,
      if (name.isNotEmpty) name,
    ];
    return parts.whereType<String>().join(' · ');
  }
}

class CalculatorSelectedAdditionalHandling {
  const CalculatorSelectedAdditionalHandling({
    required this.catalogItemId,
    required this.quantity,
    this.colorCode,
    this.cuts = const [],
    this.glassL2Mm,
    this.glassL3Mm,
  });

  factory CalculatorSelectedAdditionalHandling.fromJson(Map<String, dynamic> json) {
    final glassCut = json['glass_cut'] is Map ? Map<String, dynamic>.from(json['glass_cut'] as Map) : const <String, dynamic>{};
    return CalculatorSelectedAdditionalHandling(
      catalogItemId: _string(json['catalog_item_id']),
      quantity: _numOrDefault(json['quantity'], 0),
      colorCode: _nullableString(json['color_code']),
      cuts: _list(json['cuts']).map(CalculatorOptionCut.fromJson).toList(),
      glassL2Mm: _intOrNull(glassCut['l2_mm']),
      glassL3Mm: _intOrNull(glassCut['l3_mm']),
    );
  }

  final String catalogItemId;
  final num quantity;
  final String? colorCode;
  final List<CalculatorOptionCut> cuts;
  final int? glassL2Mm;
  final int? glassL3Mm;

  CalculatorSelectedAdditionalHandling copyWith({num? quantity, String? colorCode, List<CalculatorOptionCut>? cuts,
      int? glassL2Mm, int? glassL3Mm}) {
    return CalculatorSelectedAdditionalHandling(
      catalogItemId: catalogItemId,
      quantity: quantity ?? this.quantity,
      colorCode: colorCode ?? this.colorCode,
      cuts: cuts ?? this.cuts,
      glassL2Mm: glassL2Mm ?? this.glassL2Mm,
      glassL3Mm: glassL3Mm ?? this.glassL3Mm,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'catalog_item_id': catalogItemId,
      'quantity': quantity,
      if (colorCode?.trim().isNotEmpty == true) 'color_code': colorCode!.trim(),
      if (cuts.isNotEmpty) 'cuts': cuts.map((cut) => cut.toJson()).toList(),
      if (glassL2Mm != null || glassL3Mm != null)
        'glass_cut': {'l2_mm': glassL2Mm, 'l3_mm': glassL3Mm},
    };
  }
}

class CalculatorOptionCut {
  const CalculatorOptionCut({required this.lengthMm, required this.quantity, this.widthMm});

  factory CalculatorOptionCut.fromJson(Map<String, dynamic> json) => CalculatorOptionCut(
    lengthMm: _intOrNull(json['length_mm']) ?? 0,
    quantity: _intOrNull(json['quantity']) ?? 1,
    widthMm: _intOrNull(json['width_mm']),
  );

  final int lengthMm;
  final int quantity;
  /// GZO glass pieces only; PZSO cuts have no width.
  final int? widthMm;

  Map<String, dynamic> toJson() => {'length_mm': lengthMm, 'quantity': quantity, if (widthMm != null) 'width_mm': widthMm};
}

class CalculatorCoveringAllocation {
  const CalculatorCoveringAllocation({
    required this.allocationId,
    required this.coveringCode,
    required this.quantity,
  });

  factory CalculatorCoveringAllocation.fromJson(Map<String, dynamic> json) {
    final allocationId = _nullableString(
      json['allocation_id'] ?? json['allocationId'] ?? json['id'],
    );
    final coveringCode = _nullableString(
      json['glass_type_code'] ??
          json['glassTypeCode'] ??
          json['covering_code'] ??
          json['coveringCode'],
    );
    return CalculatorCoveringAllocation(
      allocationId: allocationId ?? '',
      coveringCode: coveringCode,
      quantity: _intOrNull(json['quantity']) ?? 0,
    );
  }

  final String allocationId;
  final String? coveringCode;
  final int quantity;

  CalculatorCoveringAllocation copyWith({
    String? allocationId,
    String? coveringCode,
    bool clearCoveringCode = false,
    int? quantity,
  }) {
    return CalculatorCoveringAllocation(
      allocationId: allocationId ?? this.allocationId,
      coveringCode:
          clearCoveringCode ? null : coveringCode ?? this.coveringCode,
      quantity: quantity ?? this.quantity,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'allocation_id': allocationId,
      if ((coveringCode ?? '').trim().isNotEmpty) ...{
        'covering_code': coveringCode,
        'glass_type_code': coveringCode,
      },
      'quantity': quantity,
    };
  }
}

class CalculatorCoveringField {
  const CalculatorCoveringField({
    required this.fieldIndex,
    required this.coveringCode,
    required this.allocations,
  });

  factory CalculatorCoveringField.fromJson(Map<String, dynamic> json) {
    final allocations = _list(
      json['covering_allocations'] ?? json['coveringAllocations'],
    )
        .map(CalculatorCoveringAllocation.fromJson)
        .where((allocation) => allocation.quantity > 0)
        .toList(growable: false);
    return CalculatorCoveringField(
      fieldIndex: _intOrNull(json['field_index'] ?? json['fieldIndex']) ?? 1,
      coveringCode: _nullableString(
        json['glass_type_code'] ??
            json['glassTypeCode'] ??
            json['covering_code'] ??
            json['coveringCode'],
      ),
      allocations: allocations,
    );
  }

  final int fieldIndex;
  final String? coveringCode;
  final List<CalculatorCoveringAllocation> allocations;

  int primaryQuantity(int totalSheets) => (totalSheets - allocations.fold<int>(
        0,
        (sum, allocation) => sum + allocation.quantity,
      ))
      .clamp(0, totalSheets)
      .toInt();

  CalculatorCoveringField copyWith({
    int? fieldIndex,
    String? coveringCode,
    bool clearCoveringCode = false,
    List<CalculatorCoveringAllocation>? allocations,
  }) {
    return CalculatorCoveringField(
      fieldIndex: fieldIndex ?? this.fieldIndex,
      coveringCode: clearCoveringCode ? null : coveringCode ?? this.coveringCode,
      allocations: allocations ?? this.allocations,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'field_index': fieldIndex,
      if ((coveringCode ?? '').trim().isNotEmpty) ...{
        'covering_code': coveringCode,
        'glass_type_code': coveringCode,
      },
      if (allocations.isNotEmpty)
        'covering_allocations': allocations.map((entry) => entry.toJson()).toList(),
    };
  }
}

class CalculatorSetContentsPreview {
  const CalculatorSetContentsPreview({
    required this.tabs,
    required this.source,
    required this.trace,
    required this.warnings,
    required this.raw,
  });

  factory CalculatorSetContentsPreview.fromJson(Map<String, dynamic> json) {
    return CalculatorSetContentsPreview(
      tabs: _list(json['tabs']).map(CalculatorSetContentTab.fromJson).toList(),
      source: _map(json['source']),
      trace: _list(json['trace']),
      warnings: _list(json['warnings']),
      raw: json,
    );
  }

  final List<CalculatorSetContentTab> tabs;
  final Map<String, dynamic> source;
  final List<Map<String, dynamic>> trace;
  final List<Map<String, dynamic>> warnings;
  final Map<String, dynamic> raw;

  List<Map<String, dynamic>> get standardBom => _list(raw['standard_bom'] ?? raw['standardBom']);
  List<Map<String, dynamic>> get calculatedBom => _list(raw['calculated_bom'] ?? raw['calculatedBom']);
  List<Map<String, dynamic>> get effectiveBom => _list(raw['effective_bom'] ?? raw['effectiveBom']);
  List<Map<String, dynamic>> get manualBom => _list(raw['manual_bom'] ?? raw['manualBom']);
  List<Map<String, dynamic>> get derivedAccessories => _list(raw['derived_accessories'] ?? raw['derivedAccessories']);
  List<Map<String, dynamic>> get setDeltaBom => _list(raw['set_delta_bom'] ?? raw['setDeltaBom']);
}

class CalculatorSetContentTab {
  const CalculatorSetContentTab({
    required this.id,
    required this.label,
    required this.items,
    this.geometryKey = const {},
  });

  factory CalculatorSetContentTab.fromJson(Map<String, dynamic> json) {
    return CalculatorSetContentTab(
      id: _string(json['id']).isEmpty ? 'part-1' : _string(json['id']),
      label: _string(json['label']).isEmpty ? 'Module 1' : _string(json['label']),
      geometryKey: _map(json['geometry_key']),
      items: _list(json['items']).map(CalculatorSetContentItem.fromJson).toList(),
    );
  }

  final String id;
  final String label;
  final Map<String, dynamic> geometryKey;
  final List<CalculatorSetContentItem> items;

  CalculatorSetContentTab copyWith({
    String? id,
    String? label,
    Map<String, dynamic>? geometryKey,
    List<CalculatorSetContentItem>? items,
  }) {
    return CalculatorSetContentTab(
      id: id ?? this.id,
      label: label ?? this.label,
      geometryKey: geometryKey ?? this.geometryKey,
      items: items ?? this.items,
    );
  }

  int? geometryInt(String key) => _intOrNull(geometryKey[key]);
  List<int> geometryIntList(String key) {
    final raw = geometryKey[key];
    if (raw is! List) return const [];
    return raw
        .map(_intOrNull)
        .whereType<int>()
        .toList(growable: false);
  }

  String? geometryString(String key) => _nullableString(geometryKey[key]);
  bool geometryBool(String key, bool fallback) =>
      _boolValue(geometryKey[key], fallback);

  String get moduleRole => _nullableString(geometryKey['role']) ?? '';
  int? get moduleWidthMm => geometryInt('width_mm');
  int? get moduleDepthMm => geometryInt('depth_mm');
  String? get moduleCoveringCode =>
      geometryString('glass_type_code') ?? geometryString('covering_code');
  List<CalculatorCoveringAllocation> get moduleCoveringAllocations =>
      _list(
        geometryKey['covering_allocations'] ??
            geometryKey['coveringAllocations'],
      )
          .map(CalculatorCoveringAllocation.fromJson)
          .where((allocation) =>
              allocation.allocationId.isNotEmpty && allocation.quantity > 0)
          .toList(growable: false);
  List<CalculatorCoveringField> get moduleCoveringFields => _list(
        geometryKey['covering_fields'] ?? geometryKey['coveringFields'],
      )
          .map(CalculatorCoveringField.fromJson)
          .where((field) => field.fieldIndex > 0)
          .toList(growable: false)
        ..sort((left, right) => left.fieldIndex.compareTo(right.fieldIndex));

  List<CalculatorCoveringField> coveringFieldsFor(
    int fieldCount,
    int sheetsPerField,
  ) {
    final normalizedFieldCount = fieldCount < 1 ? 1 : fieldCount;
    final normalizedSheets = sheetsPerField < 1 ? 1 : sheetsPerField;
    final stored = moduleCoveringFields;
    if (stored.isNotEmpty) {
      return [
        for (var index = 1; index <= normalizedFieldCount; index++)
          stored.where((field) => field.fieldIndex == index).firstOrNull ??
              CalculatorCoveringField(
                fieldIndex: index,
                coveringCode: moduleCoveringCode,
                allocations: const [],
              ),
      ];
    }

    final total = normalizedFieldCount * normalizedSheets;
    final secondary = moduleCoveringAllocations;
    final secondaryQuantity = secondary.fold<int>(
      0,
      (sum, allocation) => sum + allocation.quantity,
    );
    final sheetCodes = <String?>[
      ...List<String?>.filled(
        (total - secondaryQuantity).clamp(0, total).toInt(),
        moduleCoveringCode,
      ),
      for (final allocation in secondary)
        ...List<String?>.filled(allocation.quantity, allocation.coveringCode),
    ];
    while (sheetCodes.length < total) {
      sheetCodes.add(moduleCoveringCode);
    }

    final fields = <CalculatorCoveringField>[];
    for (var fieldIndex = 1; fieldIndex <= normalizedFieldCount; fieldIndex++) {
      final codes = sheetCodes
          .skip((fieldIndex - 1) * normalizedSheets)
          .take(normalizedSheets)
          .toList(growable: false);
      final runs = <MapEntry<String?, int>>[];
      for (final code in codes) {
        if (runs.isNotEmpty && runs.last.key == code) {
          final previous = runs.removeLast();
          runs.add(MapEntry(previous.key, previous.value + 1));
        } else {
          runs.add(MapEntry(code, 1));
        }
      }
      final primary = runs.isEmpty ? moduleCoveringCode : runs.first.key;
      final allocations = <CalculatorCoveringAllocation>[];
      for (var runIndex = 1; runIndex < runs.length; runIndex++) {
        allocations.add(
          CalculatorCoveringAllocation(
            allocationId: 'field-$fieldIndex-split-$runIndex',
            coveringCode: runs[runIndex].key,
            quantity: runs[runIndex].value,
          ),
        );
      }
      fields.add(
        CalculatorCoveringField(
          fieldIndex: fieldIndex,
          coveringCode: primary,
          allocations: allocations,
        ),
      );
    }
    return fields;
  }

  List<String> get moduleCoveringTypeCodes {
    final fields = moduleCoveringFields;
    final values = fields.isNotEmpty
        ? [
            for (final field in fields) ...[
              if ((field.coveringCode ?? '').trim().isNotEmpty)
                field.coveringCode!.trim(),
              for (final allocation in field.allocations)
                if ((allocation.coveringCode ?? '').trim().isNotEmpty)
                  allocation.coveringCode!.trim(),
            ],
          ]
        : [
            if ((moduleCoveringCode ?? '').trim().isNotEmpty)
              moduleCoveringCode!.trim(),
            for (final allocation in moduleCoveringAllocations)
              if ((allocation.coveringCode ?? '').trim().isNotEmpty)
                allocation.coveringCode!.trim(),
          ];
    return values.toSet().toList(growable: false);
  }

  CalculatorSetContentTab withCoveringFields(
    List<CalculatorCoveringField> fields,
  ) {
    final nextGeometry = <String, dynamic>{...geometryKey};
    final normalized = fields
        .where((field) => field.fieldIndex > 0)
        .map((field) => field.toJson())
        .toList(growable: false);
    if (normalized.isEmpty) {
      nextGeometry.remove('covering_fields');
      nextGeometry.remove('coveringFields');
    } else {
      nextGeometry['covering_fields'] = normalized;
      nextGeometry.remove('coveringFields');
    }
    return copyWith(geometryKey: nextGeometry);
  }

  CalculatorSetContentTab withoutCoveringFields() {
    final nextGeometry = <String, dynamic>{...geometryKey}
      ..remove('covering_fields')
      ..remove('coveringFields');
    return copyWith(geometryKey: nextGeometry);
  }

  int? get moduleMaxGlassFieldWidthMm =>
      geometryInt('max_glass_field_width_mm');

  Map<String, dynamic> get moduleManufacturingSplits => _map(
        geometryKey['manufacturing_splits'] ??
            geometryKey['manufacturingSplits'],
      );

  String manufacturingSplitMode(String kind) {
    final split = _map(moduleManufacturingSplits[kind]);
    final mode = _string(split['mode']).trim().toLowerCase();
    if (const {'auto', 'manual', 'as_glass', 'as_profile'}.contains(mode) ||
        RegExp(r'^as_module:(main|small|left|right|middle)$').hasMatch(mode)) {
      return mode;
    }
    return 'auto';
  }

  List<int> manufacturingSplitCuts(String kind) {
    final split = _map(moduleManufacturingSplits[kind]);
    final raw = split['cut_positions_mm'] ?? split['cutPositionsMm'];
    if (raw is! List) return const [];
    return raw
        .map(_intOrNull)
        .whereType<int>()
        .where((value) => value > 0)
        .toSet()
        .toList(growable: false)
      ..sort();
  }

  CalculatorSetContentTab withManufacturingSplit(
    String kind, {
    required String mode,
    required List<int> cutPositionsMm,
  }) {
    final normalizedKind = kind.trim().toLowerCase();
    if (normalizedKind != 'glass' && normalizedKind != 'profiles') return this;
    final splits = <String, dynamic>{...moduleManufacturingSplits};
    final requestedMode = mode.trim().toLowerCase();
    final normalizedMode = const {'auto', 'manual', 'as_glass', 'as_profile'}
                .contains(requestedMode) ||
            RegExp(r'^as_module:(main|small|left|right|middle)$')
                .hasMatch(requestedMode)
        ? requestedMode
        : 'auto';
    final cuts = cutPositionsMm
        .where((value) => value > 0)
        .toSet()
        .toList(growable: false)
      ..sort();
    splits[normalizedKind] = {
      'mode': normalizedMode,
      'cut_positions_mm': cuts,
    };
    final nextGeometry = <String, dynamic>{...geometryKey};
    nextGeometry['manufacturing_splits'] = splits;
    nextGeometry.remove('manufacturingSplits');
    return copyWith(geometryKey: nextGeometry);
  }

  // Backward-compatible getters kept for Set contents and older saved quotes.
  int? get blockWidthMm => moduleWidthMm;
  int? get blockDepthMm => moduleDepthMm;
  int? get blockHeightMm => geometryInt('height_mm');

  CalculatorSetContentTab duplicateAs(int index) {
    return CalculatorSetContentTab(
      id: 'part-$index',
      label: 'Module $index',
      geometryKey: geometryKey,
      items: items.map((entry) => entry.copyWith()).toList(),
    );
  }

  CalculatorSetContentTab withGeometryValue(String key, int? value) {
    final nextGeometry = <String, dynamic>{...geometryKey};
    if (value == null || value <= 0) {
      nextGeometry.remove(key);
    } else {
      nextGeometry[key] = value;
    }
    return copyWith(geometryKey: nextGeometry);
  }


  CalculatorSetContentTab withGeometryText(String key, String? value) {
    final nextGeometry = <String, dynamic>{...geometryKey};
    final normalized = value?.trim() ?? '';
    if (normalized.isEmpty) {
      nextGeometry.remove(key);
    } else {
      nextGeometry[key] = normalized;
    }
    return copyWith(geometryKey: nextGeometry);
  }

  CalculatorSetContentTab withGeometryBool(String key, bool value) {
    final nextGeometry = <String, dynamic>{...geometryKey, key: value};
    return copyWith(geometryKey: nextGeometry);
  }

  CalculatorSetContentTab withCoveringAllocations(
    List<CalculatorCoveringAllocation> allocations,
  ) {
    final nextGeometry = <String, dynamic>{...geometryKey};
    final normalized = allocations
        .where((allocation) =>
            allocation.allocationId.trim().isNotEmpty &&
            allocation.quantity > 0)
        .map((allocation) => allocation.toJson())
        .toList(growable: false);
    if (normalized.isEmpty) {
      nextGeometry.remove('covering_allocations');
      nextGeometry.remove('coveringAllocations');
    } else {
      nextGeometry['covering_allocations'] = normalized;
      nextGeometry.remove('coveringAllocations');
    }
    return copyWith(geometryKey: nextGeometry);
  }

  CalculatorSetContentTab withGeometryRole(String role) {
    final normalizedRole = role.trim();
    final nextGeometry = <String, dynamic>{...geometryKey};
    if (normalizedRole.isEmpty) {
      nextGeometry.remove('role');
    } else {
      nextGeometry['role'] = normalizedRole;
    }
    return copyWith(geometryKey: nextGeometry);
  }

  Map<String, dynamic> toCalculationJson() {
    return {
      'id': id,
      'label': label,
      if (geometryKey.isNotEmpty) 'geometry_key': geometryKey,
      'items': items.where((entry) => entry.shouldPersist).map((entry) => entry.toCalculationJson()).toList(),
    };
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'label': label,
      if (geometryKey.isNotEmpty) 'geometry_key': geometryKey,
      'items': items.where((entry) => entry.shouldPersist).map((entry) => entry.toJson()).toList(),
    };
  }
}

class CalculatorSetContentItem {
  const CalculatorSetContentItem({
    required this.catalogItemId,
    this.catalogVariantId,
    this.quantity = 1,
    this.salesUnitCode,
    this.lengthMm,
    this.name,
    this.itemTypeCode,
    this.baseCode,
    this.profileNo,
    this.articleNo,
    this.variantSku,
    this.unitCode,
    this.editableLength = false,
    this.enabled = true,
    this.raw = const {},
  });

  factory CalculatorSetContentItem.fromJson(Map<String, dynamic> json) {
    final sourceComponent = _map(json['source_component']);
    String? metaString(String snakeKey, [String? camelKey]) {
      return _nullableString(json[snakeKey]) ?? _nullableString(sourceComponent[snakeKey]) ?? (camelKey == null ? null : _nullableString(sourceComponent[camelKey]));
    }

    final itemTypeCode = metaString('item_type_code', 'itemTypeCode');
    final lengthMm = _numOrNull(json['length_mm'] ?? sourceComponent['length_mm'] ?? sourceComponent['lengthMm']);
    final editable = json['editable_length'] == true
        || sourceComponent['editable_length'] == true
        || sourceComponent['editableLength'] == true
        || (itemTypeCode ?? '').toLowerCase().contains('profile')
        || (lengthMm != null && lengthMm > 1);
    return CalculatorSetContentItem(
      catalogItemId: _string(json['catalog_item_id']),
      catalogVariantId: _nullableString(json['catalog_variant_id']),
      quantity: _numOrDefault(json['quantity'], 1),
      salesUnitCode: _nullableString(json['sales_unit_code']),
      lengthMm: lengthMm,
      name: metaString('name') ?? metaString('component_name', 'componentName'),
      itemTypeCode: itemTypeCode,
      baseCode: metaString('base_code', 'baseCode'),
      profileNo: metaString('profile_no', 'profileNo'),
      articleNo: metaString('article_no', 'articleNo'),
      variantSku: metaString('variant_sku', 'variantSku'),
      unitCode: metaString('unit_code', 'unitCode'),
      editableLength: editable,
      enabled: json['enabled'] != false,
      raw: json,
    );
  }

  final String catalogItemId;
  final String? catalogVariantId;
  final num quantity;
  final String? salesUnitCode;
  final num? lengthMm;
  final String? name;
  final String? itemTypeCode;
  final String? baseCode;
  final String? profileNo;
  final String? articleNo;
  final String? variantSku;
  final String? unitCode;
  final bool editableLength;
  final bool enabled;
  final Map<String, dynamic> raw;

  bool get isProfile => editableLength || (itemTypeCode ?? '').toLowerCase().contains('profile') || (lengthMm != null && lengthMm! > 1);

  bool get isAccessory => (itemTypeCode ?? '').toLowerCase().contains('accessory');

  Map<String, dynamic> get sourceComponent => _map(raw['source_component']);
  String get sourceType => _nullableString(sourceComponent['source_type'] ?? sourceComponent['sourceType']) ?? 'manual';
  String? get segmentId => _nullableString(sourceComponent['segment_id'] ?? sourceComponent['segmentId']);
  /// Row identity across recalculations: the segment id, else the catalog key.
  String get identity => segmentId ?? '$catalogItemId:${catalogVariantId ?? ''}:${articleNo ?? ''}';
  /// Identity of the row a manual row was copied from with "+".
  String? get duplicateOf => _nullableString(sourceComponent['duplicate_of']);
  String get overrideState => _nullableString(sourceComponent['override_state'] ?? sourceComponent['overrideState']) ?? 'automatic';
  num? get calculatedQuantity => _numOrNull(sourceComponent['calculated_quantity'] ?? sourceComponent['calculatedQuantity']);
  num? get calculatedLengthMm => _numOrNull(sourceComponent['calculated_length_mm'] ?? sourceComponent['calculatedLengthMm']);
  num? get installedLengthMm => _numOrNull(
        sourceComponent['installed_length_mm'] ??
            sourceComponent['installedLengthMm'] ??
            sourceComponent['original_length_mm'] ??
            sourceComponent['originalLengthMm'],
      );
  bool get overrideApplied => sourceComponent['override_applied'] == true || sourceComponent['overrideApplied'] == true;
  int? get stockLengthMm => _intOrNull(sourceComponent['catalog_variant_length_mm'] ?? sourceComponent['catalogVariantLengthMm']);
  int? get glassFieldIndex => _intOrNull(sourceComponent['glass_field_index'] ?? sourceComponent['glassFieldIndex']);
  int? get glassFieldCount => _intOrNull(sourceComponent['glass_field_count'] ?? sourceComponent['glassFieldCount']);
  int? get cutGroupIndex => _intOrNull(sourceComponent['cut_group_index'] ?? sourceComponent['cutGroupIndex']);
  int? get cutGroupCount => _intOrNull(sourceComponent['cut_group_count'] ?? sourceComponent['cutGroupCount']);
  bool get isCalculated => sourceType == 'calculated';
  bool get isManual => sourceType == 'manual' || sourceType == 'legacy';
  bool get isDerivedOverride => sourceType == 'derived_accessory_override' || sourceType == 'derived';
  bool get hasCalculatedValueOverride =>
      (calculatedQuantity != null && calculatedQuantity != quantity) ||
      (calculatedLengthMm != null && calculatedLengthMm != lengthMm);
  bool get isOverridden => overrideState == 'excluded' ||
      hasCalculatedValueOverride ||
      (overrideState == 'overridden' && !overrideApplied);
  bool get shouldPersist => !isCalculated || !enabled || isOverridden;

  CalculatorSetContentItem copyWith({
    String? catalogItemId,
    bool clearCatalogItem = false,
    String? catalogVariantId,
    bool clearCatalogVariant = false,
    num? quantity,
    String? salesUnitCode,
    bool clearSalesUnit = false,
    num? lengthMm,
    bool clearLength = false,
    String? name,
    String? itemTypeCode,
    String? baseCode,
    String? profileNo,
    String? articleNo,
    String? variantSku,
    String? unitCode,
    bool? editableLength,
    bool? enabled,
    Map<String, dynamic>? raw,
  }) {
    return CalculatorSetContentItem(
      catalogItemId: clearCatalogItem ? '' : catalogItemId ?? this.catalogItemId,
      catalogVariantId: clearCatalogVariant ? null : catalogVariantId ?? this.catalogVariantId,
      quantity: quantity ?? this.quantity,
      salesUnitCode: clearSalesUnit ? null : salesUnitCode ?? this.salesUnitCode,
      lengthMm: clearLength ? null : lengthMm ?? this.lengthMm,
      name: name ?? this.name,
      itemTypeCode: itemTypeCode ?? this.itemTypeCode,
      baseCode: baseCode ?? this.baseCode,
      profileNo: profileNo ?? this.profileNo,
      articleNo: articleNo ?? this.articleNo,
      variantSku: variantSku ?? this.variantSku,
      unitCode: unitCode ?? this.unitCode,
      editableLength: editableLength ?? this.editableLength,
      enabled: enabled ?? this.enabled,
      raw: raw ?? this.raw,
    );
  }

  Map<String, dynamic> toCalculationJson() {
    final sourceComponent = {
      ..._map(raw['source_component']),
      if (name != null && name!.isNotEmpty) 'name': name,
      if (itemTypeCode != null && itemTypeCode!.isNotEmpty) 'item_type_code': itemTypeCode,
      if (baseCode != null && baseCode!.isNotEmpty) 'base_code': baseCode,
      if (profileNo != null && profileNo!.isNotEmpty) 'profile_no': profileNo,
      if (articleNo != null && articleNo!.isNotEmpty) 'article_no': articleNo,
      if (variantSku != null && variantSku!.isNotEmpty) 'variant_sku': variantSku,
      if (unitCode != null && unitCode!.isNotEmpty) 'unit_code': unitCode,
      if (editableLength) 'editable_length': true,
    };

    return {
      'catalog_item_id': catalogItemId,
      if (catalogVariantId != null && catalogVariantId!.isNotEmpty) 'catalog_variant_id': catalogVariantId,
      'quantity': quantity,
      if (salesUnitCode != null && salesUnitCode!.isNotEmpty) 'sales_unit_code': salesUnitCode,
      if (lengthMm != null && lengthMm! > 0) 'length_mm': lengthMm,
      'enabled': enabled,
      if (sourceComponent.isNotEmpty) 'source_component': sourceComponent,
    };
  }

  Map<String, dynamic> toJson() {
    return {
      ...toCalculationJson(),
      if (!enabled) 'enabled': false,
    };
  }
}

class CalculatorMarkiseSelection {
  const CalculatorMarkiseSelection({
    required this.moduleIndex,
    required this.moduleRole,
    required this.typeCode,
  });

  factory CalculatorMarkiseSelection.fromJson(Map<String, dynamic> json) {
    return CalculatorMarkiseSelection(
      moduleIndex: _intOrNull(json['module_index'] ?? json['moduleIndex']),
      moduleRole: _string(json['module_role'] ?? json['moduleRole']),
      typeCode: _string(json['type_code'] ?? json['typeCode']),
    );
  }

  final int? moduleIndex;
  final String moduleRole;
  final String typeCode;

  Map<String, dynamic> toJson() => {
        if (moduleIndex != null) 'module_index': moduleIndex,
        'module_role': moduleRole,
        'type_code': typeCode,
      };
}

/// A free post placed in "Rinnenstöße und Pfosten": its edge (front = gutter side, back, side), the x from the left
/// roof edge in mm and, on a side, its depth in mm from the rear (roof.post_positions).
typedef CalculatorPostPosition = ({String edge, double xMm, double? depthMm});

class CalculatorDraft {
  const CalculatorDraft({
    this.isEinzelteile = false,
    this.reclamation = false,
    this.werk = 'Werk 1',
    this.reclamationReason,
    this.organizationId,
    this.productFamilyId,
    this.templateId,
    this.priceMode = 'dealer_sales',
    this.modelCode,
    this.widthMm,
    this.depthMm,
    this.heightMm,
    this.roofAngleDeg,
    this.roofRearHeightMm,
    this.roofFrontHeightMm,
    this.forceOddBeams = false,
    this.wallMounted = true,
    this.coveringEnabled = true,
    this.addWallSealPressurePlate = false,
    this.wallGutterBlendeLongLength = false,
    this.postPositions = const [],
    this.markiseEnabled = false,
    this.markiseExcludeFromPrice = false,
    this.markiseSelections = const [],
    this.addStaticBeamAssembly = false,
    this.staticBeamAssemblyDeclined = false,
    this.staticBeamPositionCode = 'front_overhang',
    this.staticBeamLengthCalculationMethod = 'legacy_rounded',
    this.maxGlassFieldWidthMm,
    this.coveringCode,
    this.colorCode,
    this.productionColorCode,
    this.sourceProfileColorCode,
    this.handoverTypeCode,
    this.completionWeek,
    this.deliveryLatestCode,
    this.quoteNoExternal,
    this.submissionDate,
    this.externalNotes,
    this.relatedCustomerId,
    this.branding = const {},
    this.options = const [],
    this.setContents = const [],
    this.missingSetPieceAbzugArticleNos = const [],
    this.additionalDiscountEnabled = false,
    this.additionalDiscountPct = 0,
    this.additionalDiscountReasonCode,
  });

  factory CalculatorDraft.fromCalculationJson(
    Map<String, dynamic> json, {
    String? productFamilyId,
    Map<String, dynamic>? resultJson,
  }) {
    final dimensions = _map(json['dimensions']);
    final roof = _map(json['roof']);
    final markise = _map(json['markise']);
    final additionalDiscount = _map(
      json['additional_discount'] ?? json['additionalDiscount'],
    );
    // The forced reclamation discount is derived from the flag. Do not leave
    // a manual 100% discount behind when a saved reclamation is switched off.
    if (additionalDiscount['reason_code'] == 'reclamation') {
      additionalDiscount['enabled'] = false;
      additionalDiscount['discount_pct'] = 0;
      additionalDiscount['reason_code'] = null;
    }
    final options = json['options'] is List
        ? (json['options'] as List)
            .whereType<Map>()
            .map((entry) => CalculatorSelectedOption.fromJson(Map<String, dynamic>.from(entry)))
            .toList()
        : <CalculatorSelectedOption>[];
    final inputSetContents = json['set_contents'] is List
        ? (json['set_contents'] as List)
            .whereType<Map>()
            .map((entry) => CalculatorSetContentTab.fromJson(Map<String, dynamic>.from(entry)))
            .toList()
        : <CalculatorSetContentTab>[];
    final resultSetContents = _list(
      resultJson?['setContents'] ?? resultJson?['set_contents'],
    ).map(CalculatorSetContentTab.fromJson).toList();
    final savedSetContents = _restoreSetContentItems(
      inputSetContents,
      resultSetContents,
    );
    final roofModules = _list(roof['modules']);
    final restoredSetContents = _restoreRoofModuleGeometry(
      savedSetContents,
      roofModules,
    );
    final coveringEnabledValue =
        roof['add_covering'] ?? roof['addCovering'];
    final coveringEnabled = coveringEnabledValue is bool
        ? coveringEnabledValue
        : true;
    final legacyCoveringCode = _nullableString(json['covering_code']);
    final legacyMaxGlassFieldWidth = _intOrNull(
      roof['max_glass_field_width_mm'],
    );
    final setContents = [
      for (final tab in restoredSetContents)
        tab
            .withGeometryText(
              'covering_code',
              coveringEnabled
                  ? tab.moduleCoveringCode ?? legacyCoveringCode
                  : null,
            )
            .withGeometryText(
              'glass_type_code',
              coveringEnabled
                  ? tab.moduleCoveringCode ?? legacyCoveringCode
                  : null,
            )
            .withGeometryValue(
              'max_glass_field_width_mm',
              coveringEnabled
                  ? tab.moduleMaxGlassFieldWidthMm ?? legacyMaxGlassFieldWidth
                  : null,
            )
            .withCoveringAllocations(
              coveringEnabled ? tab.moduleCoveringAllocations : const [],
            ),
    ];
    final wallMounted = roof['wall_mounted'] is bool
        ? roof['wall_mounted'] as bool
        : true;
    final savedStaticBeamPositionCode = _string(
      roof['static_beam_position_code'] ?? roof['staticBeamPositionCode'],
    );
    const validStaticBeamPositionCodes = {
      'rear_wall',
      'under_gutter',
      'front_overhang',
      'wall_extension',
    };
    final normalizedStaticBeamPositionCode =
        validStaticBeamPositionCodes.contains(savedStaticBeamPositionCode)
            ? savedStaticBeamPositionCode
            : 'front_overhang';
    final staticBeamPositionCode = !wallMounted && normalizedStaticBeamPositionCode == 'rear_wall'
        ? 'front_overhang'
        : normalizedStaticBeamPositionCode;

    return CalculatorDraft(
      isEinzelteile: json['einzelteile'] is Map,
      reclamation: _map(json['einzelteile'])['reclamation'] == true,
      werk: _nullableString(_map(json['einzelteile'])['werk']) ?? 'Werk 1',
      reclamationReason: _nullableString(_map(json['einzelteile'])['reclamation_reason']),
      organizationId: _nullableString(json['organization_id']),
      productFamilyId: productFamilyId,
      templateId: _nullableString(json['template_id']),
      priceMode: _string(json['price_mode']).isEmpty ? 'dealer_sales' : _string(json['price_mode']),
      modelCode: _nullableString(json['model_code']),
      widthMm: _intOrNull(dimensions['width_mm']),
      depthMm: _intOrNull(dimensions['depth_mm']),
      heightMm: _intOrNull(dimensions['height_mm']),
      roofAngleDeg: _intOrNull(roof['angle_deg']),
      roofRearHeightMm: _intOrNull(roof['rear_height_mm']),
      roofFrontHeightMm: _intOrNull(roof['front_height_mm']),
      forceOddBeams: roof['force_odd_beams'] is bool ? roof['force_odd_beams'] as bool : false,
      wallMounted: wallMounted,
      coveringEnabled: coveringEnabled,
      addWallSealPressurePlate:
          (roof['add_wall_seal_pressure_plate'] ?? roof['addWallSealPressurePlate']) is bool
              ? (roof['add_wall_seal_pressure_plate'] ?? roof['addWallSealPressurePlate']) as bool
              : false,
      wallGutterBlendeLongLength:
          (roof['wall_gutter_blende_long_length'] ?? roof['wallGutterBlendeLongLength']) is bool
              ? (roof['wall_gutter_blende_long_length'] ?? roof['wallGutterBlendeLongLength']) as bool
              : false,
      postPositions: [
        for (final position in _list(roof['post_positions']))
          if (_numOrNull(position['x_mm']) != null)
            (
              edge: position['edge'] == 'back' || position['edge'] == 'side' ? position['edge'] as String : 'front',
              xMm: _numOrNull(position['x_mm'])!.toDouble(),
              depthMm: _numOrNull(position['depth_mm'])?.toDouble(),
            ),
      ],
      markiseEnabled: markise['enabled'] is bool ? markise['enabled'] as bool : false,
      markiseExcludeFromPrice: markise['exclude_from_price'] is bool
          ? markise['exclude_from_price'] as bool
          : false,
      markiseSelections: _list(markise['segments'])
          .map(CalculatorMarkiseSelection.fromJson)
          .where((entry) => entry.moduleRole.isNotEmpty && entry.typeCode.isNotEmpty)
          .toList(growable: false),
      addStaticBeamAssembly: (roof['add_static_beam_assembly'] ?? roof['addStaticBeamAssembly']) is bool
          ? (roof['add_static_beam_assembly'] ?? roof['addStaticBeamAssembly']) as bool
          : false,
      staticBeamAssemblyDeclined: roof['static_beam_assembly_declined'] == true,
      staticBeamPositionCode: staticBeamPositionCode,
      staticBeamLengthCalculationMethod: _staticBeamLengthCalculationMethod(
        roof['static_beam_length_calculation_method'] ??
            roof['staticBeamLengthCalculationMethod'],
      ),
      maxGlassFieldWidthMm: coveringEnabled
          ? _intOrNull(roof['max_glass_field_width_mm'])
          : null,
      coveringCode: coveringEnabled
          ? _nullableString(json['covering_code'])
          : null,
      colorCode: _nullableString(json['color_code']),
      productionColorCode: _nullableString(
        json['production_color_code'] ?? json['productionColorCode'],
      ),
      sourceProfileColorCode: _nullableString(
        json['source_profile_color_code'] ?? json['sourceProfileColorCode'],
      ),
      handoverTypeCode: _nullableString(json['handover_type_code']),
      completionWeek: _intOrNull(json['completion_week'] ?? json['completionWeek']),
      deliveryLatestCode: _nullableString(
        json['delivery_latest_code'] ?? json['deliveryLatestCode'],
      ),
      quoteNoExternal: _nullableString(json['quote_no_external'] ?? json['quoteNoExternal']),
      submissionDate: _nullableString(json['submission_date'] ?? json['submissionDate']),
      externalNotes: _nullableString(json['external_notes'] ?? json['externalNotes']),
      relatedCustomerId: _nullableString(json['related_customer_id'] ?? json['relatedCustomerId']),
      branding: _map(json['branding']),
      options: options,
      setContents: setContents,
      missingSetPieceAbzugArticleNos: _stringList(
        json['missing_set_piece_abzug_article_nos'] ??
            json['missingSetPieceAbzugArticleNos'],
      ),
      additionalDiscountEnabled: additionalDiscount['enabled'] is bool
          ? additionalDiscount['enabled'] as bool
          : false,
      additionalDiscountPct:
          _numOrNull(additionalDiscount['discount_pct'] ?? additionalDiscount['discountPct']) ?? 0,
      additionalDiscountReasonCode: _nullableString(
        additionalDiscount['reason_code'] ?? additionalDiscount['reasonCode'],
      ),
    );
  }

  final bool isEinzelteile;
  final bool reclamation;
  final String werk;
  final String? reclamationReason;
  final String? organizationId;
  final String? productFamilyId;
  final String? templateId;
  final String priceMode;
  final String? modelCode;
  final int? widthMm;
  final int? depthMm;
  final int? heightMm;
  final int? roofAngleDeg;
  final int? roofRearHeightMm;
  final int? roofFrontHeightMm;
  final bool forceOddBeams;
  final bool wallMounted;
  final bool coveringEnabled;
  final bool addWallSealPressurePlate;
  final bool wallGutterBlendeLongLength;
  final List<CalculatorPostPosition> postPositions;
  final bool markiseEnabled;
  final bool markiseExcludeFromPrice;
  final List<CalculatorMarkiseSelection> markiseSelections;
  final bool addStaticBeamAssembly;
  // Switched off by hand: the server then keeps it off at a profile cut (warning only).
  final bool staticBeamAssemblyDeclined;
  final String staticBeamPositionCode;
  final String staticBeamLengthCalculationMethod;
  final int? maxGlassFieldWidthMm;
  final String? coveringCode;
  final String? colorCode;
  final String? productionColorCode;
  final String? sourceProfileColorCode;
  final String? handoverTypeCode;
  final int? completionWeek;
  final String? deliveryLatestCode;
  final String? quoteNoExternal;
  final String? submissionDate;
  final String? externalNotes;
  final String? relatedCustomerId;
  final Map<String, dynamic> branding;
  final List<CalculatorSelectedOption> options;
  final List<CalculatorSetContentTab> setContents;
  final List<String> missingSetPieceAbzugArticleNos;
  final bool additionalDiscountEnabled;
  final num additionalDiscountPct;
  final String? additionalDiscountReasonCode;

  CalculatorDraft copyWith({
    bool? isEinzelteile,
    bool? reclamation,
    String? werk,
    String? reclamationReason,
    String? organizationId,
    bool clearOrganization = false,
    String? productFamilyId,
    bool clearProductFamily = false,
    String? templateId,
    bool clearTemplate = false,
    String? priceMode,
    String? modelCode,
    bool clearModel = false,
    int? widthMm,
    bool clearWidth = false,
    int? depthMm,
    bool clearDepth = false,
    int? heightMm,
    bool clearHeight = false,
    int? roofAngleDeg,
    bool clearRoofAngle = false,
    int? roofRearHeightMm,
    bool clearRoofRearHeight = false,
    int? roofFrontHeightMm,
    bool clearRoofFrontHeight = false,
    bool? forceOddBeams,
    bool? wallMounted,
    bool? coveringEnabled,
    bool? addWallSealPressurePlate,
    bool? wallGutterBlendeLongLength,
    List<CalculatorPostPosition>? postPositions,
    bool? markiseEnabled,
    bool? markiseExcludeFromPrice,
    List<CalculatorMarkiseSelection>? markiseSelections,
    bool? addStaticBeamAssembly,
    bool? staticBeamAssemblyDeclined,
    String? staticBeamPositionCode,
    String? staticBeamLengthCalculationMethod,
    int? maxGlassFieldWidthMm,
    bool clearMaxGlassFieldWidth = false,
    String? coveringCode,
    bool clearCovering = false,
    String? colorCode,
    bool clearColor = false,
    String? productionColorCode,
    bool clearProductionColorCode = false,
    String? sourceProfileColorCode,
    bool clearSourceProfileColorCode = false,
    String? handoverTypeCode,
    bool clearHandover = false,
    int? completionWeek,
    bool clearCompletionWeek = false,
    String? deliveryLatestCode,
    bool clearDeliveryLatest = false,
    String? quoteNoExternal,
    bool clearQuoteNoExternal = false,
    String? submissionDate,
    bool clearSubmissionDate = false,
    String? externalNotes,
    bool clearExternalNotes = false,
    String? relatedCustomerId,
    bool clearRelatedCustomer = false,
    Map<String, dynamic>? branding,
    bool clearBranding = false,
    List<CalculatorSelectedOption>? options,
    List<CalculatorSetContentTab>? setContents,
    List<String>? missingSetPieceAbzugArticleNos,
    bool? additionalDiscountEnabled,
    num? additionalDiscountPct,
    String? additionalDiscountReasonCode,
    bool clearAdditionalDiscountReasonCode = false,
  }) {
    return CalculatorDraft(
      isEinzelteile: isEinzelteile ?? this.isEinzelteile,
      reclamation: reclamation ?? this.reclamation,
      werk: werk ?? this.werk,
      reclamationReason: reclamationReason ?? this.reclamationReason,
      organizationId: clearOrganization ? null : organizationId ?? this.organizationId,
      productFamilyId: clearProductFamily ? null : productFamilyId ?? this.productFamilyId,
      templateId: clearTemplate ? null : templateId ?? this.templateId,
      priceMode: priceMode ?? this.priceMode,
      modelCode: clearModel ? null : modelCode ?? this.modelCode,
      widthMm: clearWidth ? null : widthMm ?? this.widthMm,
      depthMm: clearDepth ? null : depthMm ?? this.depthMm,
      heightMm: clearHeight ? null : heightMm ?? this.heightMm,
      roofAngleDeg: clearRoofAngle ? null : roofAngleDeg ?? this.roofAngleDeg,
      roofRearHeightMm: clearRoofRearHeight ? null : roofRearHeightMm ?? this.roofRearHeightMm,
      roofFrontHeightMm: clearRoofFrontHeight ? null : roofFrontHeightMm ?? this.roofFrontHeightMm,
      forceOddBeams: forceOddBeams ?? this.forceOddBeams,
      wallMounted: wallMounted ?? this.wallMounted,
      coveringEnabled: coveringEnabled ?? this.coveringEnabled,
      addWallSealPressurePlate:
          addWallSealPressurePlate ?? this.addWallSealPressurePlate,
      wallGutterBlendeLongLength:
          wallGutterBlendeLongLength ?? this.wallGutterBlendeLongLength,
      postPositions: postPositions ?? this.postPositions,
      markiseEnabled: markiseEnabled ?? this.markiseEnabled,
      markiseExcludeFromPrice:
          markiseExcludeFromPrice ?? this.markiseExcludeFromPrice,
      markiseSelections: markiseSelections ?? this.markiseSelections,
      addStaticBeamAssembly:
          addStaticBeamAssembly ?? this.addStaticBeamAssembly,
      staticBeamAssemblyDeclined:
          staticBeamAssemblyDeclined ?? this.staticBeamAssemblyDeclined,
      staticBeamPositionCode:
          staticBeamPositionCode ?? this.staticBeamPositionCode,
      staticBeamLengthCalculationMethod: staticBeamLengthCalculationMethod ??
          this.staticBeamLengthCalculationMethod,
      maxGlassFieldWidthMm: clearMaxGlassFieldWidth ? null : maxGlassFieldWidthMm ?? this.maxGlassFieldWidthMm,
      coveringCode: clearCovering ? null : coveringCode ?? this.coveringCode,
      colorCode: clearColor ? null : colorCode ?? this.colorCode,
      productionColorCode:
          clearProductionColorCode ? null : productionColorCode ?? this.productionColorCode,
      sourceProfileColorCode: clearSourceProfileColorCode
          ? null
          : sourceProfileColorCode ?? this.sourceProfileColorCode,
      handoverTypeCode: clearHandover ? null : handoverTypeCode ?? this.handoverTypeCode,
      completionWeek: clearCompletionWeek ? null : completionWeek ?? this.completionWeek,
      deliveryLatestCode:
          clearDeliveryLatest ? null : deliveryLatestCode ?? this.deliveryLatestCode,
      quoteNoExternal: clearQuoteNoExternal ? null : quoteNoExternal ?? this.quoteNoExternal,
      submissionDate: clearSubmissionDate ? null : submissionDate ?? this.submissionDate,
      externalNotes: clearExternalNotes ? null : externalNotes ?? this.externalNotes,
      relatedCustomerId: clearRelatedCustomer ? null : relatedCustomerId ?? this.relatedCustomerId,
      branding: clearBranding ? const {} : branding ?? this.branding,
      options: options ?? this.options,
      setContents: setContents ?? this.setContents,
      missingSetPieceAbzugArticleNos:
          missingSetPieceAbzugArticleNos ?? this.missingSetPieceAbzugArticleNos,
      additionalDiscountEnabled:
          additionalDiscountEnabled ?? this.additionalDiscountEnabled,
      additionalDiscountPct:
          additionalDiscountPct ?? this.additionalDiscountPct,
      additionalDiscountReasonCode: clearAdditionalDiscountReasonCode
          ? null
          : additionalDiscountReasonCode ?? this.additionalDiscountReasonCode,
    );
  }


  String? get _commonCoveringCode {
    if (!coveringEnabled) return null;
    final codes = setContents
        .expand((tab) => tab.moduleCoveringTypeCodes)
        .map((value) => value.trim())
        .where((value) => value.isNotEmpty)
        .toSet();
    if (codes.length == 1) return codes.first;
    if (codes.isEmpty && (coveringCode ?? '').trim().isNotEmpty) {
      return coveringCode!.trim();
    }
    return null;
  }

  Map<String, dynamic> _roofJson() {
    final moduleJson = <Map<String, dynamic>>[];
    for (final tab in setContents) {
      final role = tab.moduleRole.trim();
      final width = tab.moduleWidthMm;
      final depth = tab.moduleDepthMm;
      if (role.isEmpty && width == null && depth == null) continue;
      final fieldCoverings = tab.moduleCoveringFields.isNotEmpty
          ? tab.moduleCoveringFields
          : [
              CalculatorCoveringField(
                fieldIndex: 1,
                coveringCode: tab.moduleCoveringCode ?? coveringCode,
                allocations: tab.moduleCoveringAllocations,
              ),
            ];
      final primaryCovering = fieldCoverings
          .map((field) => field.coveringCode?.trim())
          .whereType<String>()
          .where((value) => value.isNotEmpty)
          .firstOrNull;
      moduleJson.add({
        'role': role.isEmpty ? 'main' : role,
        if (width != null) 'width_mm': width,
        if (depth != null) 'depth_mm': depth,
        if (coveringEnabled && primaryCovering != null) ...{
          'covering_code': primaryCovering,
          'glass_type_code': primaryCovering,
        },
        if (coveringEnabled && tab.moduleCoveringAllocations.isNotEmpty)
          'covering_allocations': tab.moduleCoveringAllocations
              .map((allocation) => allocation.toJson())
              .toList(),
        if (coveringEnabled && fieldCoverings.any((field) =>
            (field.coveringCode ?? '').trim().isNotEmpty ||
            field.allocations.isNotEmpty))
          'covering_fields': fieldCoverings
              .map((field) => field.toJson())
              .toList(),
        if (coveringEnabled &&
            (tab.moduleMaxGlassFieldWidthMm ?? maxGlassFieldWidthMm) != null)
          'max_glass_field_width_mm':
              tab.moduleMaxGlassFieldWidthMm ?? maxGlassFieldWidthMm,
        if (tab.moduleManufacturingSplits.isNotEmpty)
          'manufacturing_splits': tab.moduleManufacturingSplits,
      });
    }

    final hasRoofData = (modelCode != null && modelCode!.isNotEmpty) ||
        roofAngleDeg != null ||
        roofRearHeightMm != null ||
        roofFrontHeightMm != null ||
        moduleJson.isNotEmpty;
    if (!hasRoofData) return const {};

    return {
      if (modelCode != null && modelCode!.isNotEmpty) 'model_code': modelCode,
      if (roofAngleDeg != null) 'angle_deg': roofAngleDeg,
      if (roofRearHeightMm != null) 'rear_height_mm': roofRearHeightMm,
      if (roofFrontHeightMm != null) 'front_height_mm': roofFrontHeightMm,
      'force_odd_beams': forceOddBeams,
      'wall_mounted': wallMounted,
      'add_covering': coveringEnabled,
      'add_wall_seal_pressure_plate': addWallSealPressurePlate,
      'wall_gutter_blende_long_length': wallGutterBlendeLongLength,
      if (postPositions.isNotEmpty)
        'post_positions': [
          for (final position in postPositions)
            {'edge': position.edge, 'x_mm': position.xMm, if (position.depthMm != null) 'depth_mm': position.depthMm},
        ],
      'add_static_beam_assembly': addStaticBeamAssembly,
      if (staticBeamAssemblyDeclined) 'static_beam_assembly_declined': true,
      'static_beam_position_code': staticBeamPositionCode,
      'static_beam_length_calculation_method':
          staticBeamLengthCalculationMethod,
      if (coveringEnabled && maxGlassFieldWidthMm != null)
        'max_glass_field_width_mm': maxGlassFieldWidthMm,
      if (moduleJson.isNotEmpty) 'modules': moduleJson,
    };
  }

  Map<String, dynamic> _baseJson({required List<Map<String, dynamic>> setContentsJson}) {
    return {
      if (isEinzelteile) 'einzelteile': { 'reclamation': reclamation, 'werk': werk, 'reclamation_reason': reclamationReason },
      if (organizationId != null && organizationId!.isNotEmpty) 'organization_id': organizationId,
      if (templateId != null && templateId!.isNotEmpty) 'template_id': templateId,
      'price_mode': priceMode,
      if (modelCode != null && modelCode!.isNotEmpty) 'model_code': modelCode,
      'dimensions': {
        if (widthMm != null) 'width_mm': widthMm,
        if (depthMm != null) 'depth_mm': depthMm,
        if (heightMm != null) 'height_mm': heightMm,
      },
      if (!isEinzelteile && _roofJson().isNotEmpty) 'roof': _roofJson(),
      'markise': {
        'enabled': !isEinzelteile && markiseEnabled,
        'exclude_from_price': markiseExcludeFromPrice,
        'segments': markiseSelections.map((entry) => entry.toJson()).toList(),
      },
      if (_commonCoveringCode != null) 'covering_code': _commonCoveringCode,
      if (colorCode != null && colorCode!.isNotEmpty) 'color_code': colorCode,
      if (productionColorCode != null && productionColorCode!.trim().isNotEmpty)
        'production_color_code': productionColorCode!.trim(),
      if (sourceProfileColorCode != null && sourceProfileColorCode!.trim().isNotEmpty)
        'source_profile_color_code': sourceProfileColorCode!.trim(),
      if (handoverTypeCode != null && handoverTypeCode!.isNotEmpty) 'handover_type_code': handoverTypeCode,
      if (completionWeek != null) 'completion_week': completionWeek,
      if (deliveryLatestCode != null && deliveryLatestCode!.isNotEmpty)
        'delivery_latest_code': deliveryLatestCode,
      if (quoteNoExternal != null && quoteNoExternal!.isNotEmpty) 'quote_no_external': quoteNoExternal,
      if (submissionDate != null && submissionDate!.isNotEmpty) 'submission_date': submissionDate,
      if (externalNotes != null && externalNotes!.isNotEmpty) 'external_notes': externalNotes,
      if (relatedCustomerId != null && relatedCustomerId!.isNotEmpty) 'related_customer_id': relatedCustomerId,
      if (branding.isNotEmpty) 'branding': branding,
      'options': options.map((entry) => entry.toJson()).toList(),
      'set_contents': setContentsJson,
      'missing_set_piece_abzug_article_nos': missingSetPieceAbzugArticleNos,
      'additional_discount': {
        'enabled': isEinzelteile && reclamation || additionalDiscountEnabled,
        'discount_pct': isEinzelteile && reclamation ? 100 : additionalDiscountPct,
        if (isEinzelteile && reclamation)
          'reason_code': 'reclamation'
        else if ((additionalDiscountReasonCode ?? '').trim().isNotEmpty)
          'reason_code': additionalDiscountReasonCode!.trim(),
      },
      'language_code': 'de',
    };
  }

  Map<String, dynamic> toCalculationJson() {
    final activeSetContents = setContents
        .map((entry) => entry.toCalculationJson())
        .where((entry) => (entry['items'] as List).isNotEmpty)
        .toList();

    return _baseJson(setContentsJson: activeSetContents);
  }

  Map<String, dynamic> toWorkspaceJson() {
    return _baseJson(
      setContentsJson: setContents.map((entry) => entry.toJson()).toList(),
    );
  }

  bool differsFromLoadedQuote(LoadedQuote quote) {
    return _stableJson(toWorkspaceJson()) != _stableJson(quote.normalizedInput);
  }

  bool hasSameBuyerAndShipToAs(LoadedQuote quote) {
    // The seller (VD) as organization is saved without buyer, as on the server.
    final currentBuyer = organizationId == quote.sellerOrganizationId ? '' : organizationId ?? '';
    return (quote.buyerOrganizationId ?? '') == currentBuyer &&
        (quote.shipToOrganizationId ?? '') == currentBuyer;
  }

  /// Save under the number of the loaded quote: Overwrite (draft) or Korrektur (calculated / approved / sent).
  /// Both need the same customer and Kommission, a Korrektur also changed input and the same B2B customer;
  /// otherwise only As New (null).
  SaveQuoteMode? inPlaceSaveModeFor(LoadedQuote? quote) {
    if (quote == null ||
        !hasSameBuyerAndShipToAs(quote) ||
        (quote.quoteNoExternal ?? '').trim() != (quoteNoExternal ?? '').trim()) {
      return null;
    }
    if (quote.statusCode == 'draft') return SaveQuoteMode.overwrite;
    final sameB2bCustomer = (relatedCustomerId ?? '') == (_nullableString(quote.input['related_customer_id']) ?? '');
    return const {'calculated', 'approved', 'sent'}.contains(quote.statusCode) &&
            sameB2bCustomer &&
            differsFromLoadedQuote(quote)
        ? SaveQuoteMode.korrektur
        : null;
  }
}

class CalculatorSelectedOption {
  const CalculatorSelectedOption({
    this.optionCode,
    this.catalogItemId,
    this.catalogVariantId,
    this.quantity = 1,
    this.salesUnitCode,
    this.lengthMm,
    this.widthMm,
    this.colorCode,
    this.schraegCount,
    this.additionalHandlings = const [],
  });

  factory CalculatorSelectedOption.fromJson(Map<String, dynamic> json) {
    return CalculatorSelectedOption(
      optionCode: _nullableString(json['option_code']),
      catalogItemId: _nullableString(json['catalog_item_id']),
      catalogVariantId: _nullableString(json['catalog_variant_id']),
      salesUnitCode: _nullableString(json['sales_unit_code']),
      lengthMm: _intOrNull(json['length_mm']),
      widthMm: _intOrNull(json['width_mm']),
      colorCode: _nullableString(json['color_code']),
      quantity: _numOrDefault(json['quantity'], 1),
      schraegCount: _intOrNull(json['schraeg_count']),
      additionalHandlings: _list(json['additional_handlings'])
          .map(CalculatorSelectedAdditionalHandling.fromJson)
          .where((entry) => entry.catalogItemId.isNotEmpty && entry.quantity > 0)
          .toList(),
    );
  }

  final String? optionCode;
  final String? catalogItemId;
  final String? catalogVariantId;
  final num quantity;
  final String? salesUnitCode;
  final int? lengthMm;
  final int? widthMm;
  final String? colorCode;
  final int? schraegCount;
  final List<CalculatorSelectedAdditionalHandling> additionalHandlings;


  CalculatorSelectedOption copyWith({
    String? optionCode,
    bool clearOptionCode = false,
    String? catalogItemId,
    bool clearCatalogItem = false,
    String? catalogVariantId,
    bool clearCatalogVariant = false,
    num? quantity,
    String? salesUnitCode,
    bool clearSalesUnit = false,
    int? widthMm,
    bool clearWidth = false,
    String? colorCode,
    bool clearColor = false,
    int? lengthMm,
    bool clearLength = false,
    int? schraegCount,
    bool clearSchraeg = false,
    List<CalculatorSelectedAdditionalHandling>? additionalHandlings,
  }) {
    return CalculatorSelectedOption(
      optionCode: clearOptionCode ? null : optionCode ?? this.optionCode,
      catalogItemId: clearCatalogItem ? null : catalogItemId ?? this.catalogItemId,
      catalogVariantId: clearCatalogVariant ? null : catalogVariantId ?? this.catalogVariantId,
      quantity: quantity ?? this.quantity,
      salesUnitCode: clearSalesUnit ? null : salesUnitCode ?? this.salesUnitCode,
      widthMm: clearWidth ? null : widthMm ?? this.widthMm,
      colorCode: clearColor ? null : colorCode ?? this.colorCode,
      lengthMm: clearLength ? null : lengthMm ?? this.lengthMm,
      schraegCount: clearSchraeg ? null : schraegCount ?? this.schraegCount,
      additionalHandlings: additionalHandlings ?? this.additionalHandlings,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      if (optionCode != null && optionCode!.isNotEmpty) 'option_code': optionCode,
      if (catalogItemId != null && catalogItemId!.isNotEmpty) 'catalog_item_id': catalogItemId,
      if (catalogVariantId != null && catalogVariantId!.isNotEmpty) 'catalog_variant_id': catalogVariantId,
      'quantity': quantity,
      if (salesUnitCode != null && salesUnitCode!.isNotEmpty) 'sales_unit_code': salesUnitCode,
      if (widthMm != null) 'width_mm': widthMm,
      if (colorCode?.isNotEmpty == true) 'color_code': colorCode,
      if (lengthMm != null && lengthMm! > 0) 'length_mm': lengthMm,
      if (schraegCount != null && schraegCount! > 0) 'schraeg_count': schraegCount,
      if (additionalHandlings.isNotEmpty)
        'additional_handlings': additionalHandlings.map((entry) => entry.toJson()).toList(),
    };
  }
}

class CalculatorResult {
  const CalculatorResult({
    required this.status,
    required this.currency,
    required this.price,
    required this.commercialViews,
    required this.visibleLines,
    required this.summary,
    required this.warnings,
    required this.weights,
    required this.internalPrice,
    required this.sources,
    required this.bom,
    required this.glassLines,
    required this.baseBom,
    required this.optionBom,
    required this.setContentBom,
    required this.calculatedBom,
    required this.effectiveSetBom,
    required this.manualBom,
    required this.derivedAccessories,
    required this.setDeltaBom,
    required this.reserveItems,
    required this.reserveWarnings,
    required this.derivedAccessoryDiagnostics,
    required this.manualComponentDiagnostics,
    required this.setDeltaDiagnostics,
    required this.optionDiagnostics,
    required this.setContentDiagnostics,
    required this.trace,
    required this.raw,
  });

  factory CalculatorResult.fromJson(Map<String, dynamic> json) {
    return CalculatorResult(
      status: _string(json['status']),
      currency: _string(json['currency']),
      price: _map(json['price']),
      commercialViews: _map(json['commercialViews'] ?? json['commercial_views']),
      visibleLines: _list(_visibleLineItems(json['visibleLines'])),
      summary: _list(json['summary']),
      warnings: _list(json['warnings']),
      weights: _map(json['weights']),
      internalPrice: _map(json['internalPrice']),
      sources: _map(json['sources']),
      bom: _list(json['bom']),
      glassLines: _list(json['glassLines'] ?? json['glass_lines']),
      baseBom: _list(json['baseBom'] ?? json['base_bom']),
      optionBom: _list(json['optionBom'] ?? json['option_bom']),
      setContentBom: _list(json['setContentBom'] ?? json['set_content_bom']),
      calculatedBom: _list(json['calculatedBom'] ?? json['calculated_bom']),
      effectiveSetBom: _list(json['effectiveSetBom'] ?? json['effective_set_bom']),
      manualBom: _list(json['manualBom'] ?? json['manual_bom']),
      derivedAccessories: _list(json['derivedAccessories'] ?? json['derived_accessories']),
      setDeltaBom: _list(json['setDeltaBom'] ?? json['set_delta_bom']),
      reserveItems: _list(json['reserveItems'] ?? json['reserve_items']),
      reserveWarnings: _stringList(
        json['reserveWarnings'] ?? json['reserve_warnings'],
      ),
      derivedAccessoryDiagnostics: _list(json['derivedAccessoryDiagnostics'] ?? json['derived_accessory_diagnostics']),
      manualComponentDiagnostics: _list(json['manualComponentDiagnostics'] ?? json['manual_component_diagnostics']),
      setDeltaDiagnostics: _list(json['setDeltaDiagnostics'] ?? json['set_delta_diagnostics']),
      optionDiagnostics: _list(
        _diagnosticItems(
          json['optionDiagnostics'] ?? json['option_diagnostics'],
        ),
      ),
      setContentDiagnostics: _list(json['setContentDiagnostics'] ?? json['set_content_diagnostics']),
      trace: _list(json['trace']),
      raw: json,
    );
  }

  final String status;
  final String currency;
  final Map<String, dynamic> price;
  final Map<String, dynamic> commercialViews;
  final List<Map<String, dynamic>> visibleLines;

  Map<String, dynamic> get b2bCommercialView => _map(commercialViews['b2b']);
  Map<String, dynamic> get b2bPrice => _map(b2bCommercialView['price']);
  List<Map<String, dynamic>> get b2bVisibleLines =>
      _list(_visibleLineItems(b2bCommercialView['visibleLines']));
  bool get hasB2bCommercialView => b2bCommercialView.isNotEmpty;
  final List<Map<String, dynamic>> summary;
  final List<Map<String, dynamic>> warnings;
  final Map<String, dynamic> weights;
  final Map<String, dynamic> internalPrice;
  final Map<String, dynamic> sources;
  final List<Map<String, dynamic>> bom;
  final List<Map<String, dynamic>> glassLines;
  final List<Map<String, dynamic>> baseBom;
  final List<Map<String, dynamic>> optionBom;
  final List<Map<String, dynamic>> setContentBom;
  final List<Map<String, dynamic>> calculatedBom;
  final List<Map<String, dynamic>> effectiveSetBom;
  final List<Map<String, dynamic>> manualBom;
  final List<Map<String, dynamic>> derivedAccessories;
  final List<Map<String, dynamic>> setDeltaBom;
  final List<Map<String, dynamic>> reserveItems;
  final List<String> reserveWarnings;
  final List<Map<String, dynamic>> derivedAccessoryDiagnostics;
  final List<Map<String, dynamic>> manualComponentDiagnostics;
  final List<Map<String, dynamic>> setDeltaDiagnostics;
  final List<Map<String, dynamic>> optionDiagnostics;
  final List<Map<String, dynamic>> setContentDiagnostics;
  final List<Map<String, dynamic>> trace;
  final Map<String, dynamic> raw;

  List<CalculatorSetContentTab> get setContents => _list(
        raw['setContents'] ?? raw['set_contents'],
      )
          .map(CalculatorSetContentTab.fromJson)
          .toList(growable: false);
}

class SavedQuote {
  const SavedQuote({
    required this.id,
    required this.quoteNo,
    required this.statusCode,
    this.createdAt,
  });

  factory SavedQuote.fromJson(Map<String, dynamic> json) {
    return SavedQuote(
      id: _string(json['id']),
      quoteNo: _string(json['quote_no'] ?? json['quoteNo']),
      statusCode: _string(json['status_code'] ?? json['statusCode']),
      createdAt: _nullableString(
        json['updated_at'] ?? json['updatedAt'] ?? json['created_at'] ?? json['createdAt'],
      ),
    );
  }

  final String id;
  final String quoteNo;
  final String statusCode;
  final String? createdAt;
}

class LoadedQuote {
  const LoadedQuote({
    required this.id,
    required this.quoteNo,
    required this.statusCode,
    required this.input,
    this.orderTypeCode,
    this.korrekturJson = const {},
    this.productFamilyId,
    this.resultJson,
    this.sellerOrganizationId,
    this.buyerOrganizationId,
    this.shipToOrganizationId,
    this.quoteNoExternal,
    this.externalNotes,
    this.createdAt,
    this.catalogItems = const [],
    this.catalogVariants = const [],
    this.catalogWarnings = const [],
  });

  factory LoadedQuote.fromJson(Map<String, dynamic> json) {
    final quote = _map(json['quote']);
    final quoteNoExternal = _nullableString(quote['quote_no_external'] ?? json['quote_no_external']);
    final submissionDate = _nullableString(quote['submission_date'] ?? json['submission_date']);
    final externalNotes = _nullableString(quote['external_notes'] ?? json['external_notes']);
    final input = Map<String, dynamic>.from(_map(json['input'] ?? quote['input_json']));
    if (quoteNoExternal != null && quoteNoExternal.isNotEmpty) input['quote_no_external'] = quoteNoExternal;
    if (submissionDate != null && submissionDate.isNotEmpty) input['submission_date'] = submissionDate;
    if (externalNotes != null && externalNotes.isNotEmpty) input['external_notes'] = externalNotes;
    final catalogContext = _map(json['catalog_context'] ?? json['catalogContext']);
    final catalogWarnings = _list(json['catalog_warnings'] ?? json['catalogWarnings']);
    final rawResult = json['result'] ?? quote['result_json'];
    final resultJson = rawResult is Map ? Map<String, dynamic>.from(rawResult) : null;
    if (resultJson != null && catalogWarnings.isNotEmpty) {
      final existingWarnings = _list(resultJson['warnings']);
      resultJson['warnings'] = [...existingWarnings, ...catalogWarnings];
    }
    return LoadedQuote(
      id: _string(quote['id'] ?? json['id']),
      quoteNo: _string(quote['quote_no'] ?? quote['quoteNo'] ?? json['quote_no'] ?? json['quoteNo']),
      statusCode: _string(quote['status_code'] ?? quote['statusCode'] ?? json['status_code'] ?? json['statusCode']),
      input: input,
      orderTypeCode: _nullableString(quote['order_type_code']),
      korrekturJson: _map(quote['korrektur_json']),
      productFamilyId: _nullableString(quote['product_family_id'] ?? json['product_family_id']),
      resultJson: resultJson,
      sellerOrganizationId: _nullableString(quote['seller_organization_id'] ?? json['seller_organization_id']),
      buyerOrganizationId: _nullableString(quote['buyer_organization_id'] ?? json['buyer_organization_id']),
      shipToOrganizationId: _nullableString(quote['ship_to_organization_id'] ?? json['ship_to_organization_id']),
      quoteNoExternal: quoteNoExternal,
      externalNotes: externalNotes,
      catalogItems: _list(catalogContext['items'])
          .map(CalculatorCatalogItemOption.fromJson)
          .toList(growable: false),
      catalogVariants: _list(catalogContext['variants'])
          .map(CalculatorCatalogVariantOption.fromJson)
          .toList(growable: false),
      catalogWarnings: catalogWarnings,
      createdAt: _nullableString(
        quote['updated_at'] ??
            quote['updatedAt'] ??
            json['updated_at'] ??
            json['updatedAt'] ??
            quote['created_at'] ??
            quote['createdAt'] ??
            json['created_at'] ??
            json['createdAt'],
      ),
    );
  }

  final String id;
  final String quoteNo;
  final String statusCode;
  final Map<String, dynamic> input;
  final String? orderTypeCode;
  final Map<String, dynamic> korrekturJson;
  final String? productFamilyId;
  final Map<String, dynamic>? resultJson;
  final String? sellerOrganizationId;
  final String? buyerOrganizationId;
  final String? shipToOrganizationId;
  final String? quoteNoExternal;
  final String? externalNotes;
  final String? createdAt;
  final List<CalculatorCatalogItemOption> catalogItems;
  final List<CalculatorCatalogVariantOption> catalogVariants;
  final List<Map<String, dynamic>> catalogWarnings;

  int get korrekturNo => quoteKorrekturNo(korrekturJson, orderTypeCode);

  Map<String, dynamic> get normalizedInput => CalculatorDraft.fromCalculationJson(
        input,
        productFamilyId: productFamilyId,
      ).toWorkspaceJson();

  /// Status-only copy used after a background submit / status change so the
  /// workspace does not have to reload the whole quote from the server.
  /// The catalog lists are reused by reference on purpose: they are watched by
  /// calculatorContextProvider, which must not refetch the calculator context
  /// (and blank the workspace) just because the quote status changed.
  LoadedQuote withStatusCode(String value, {String? orderTypeCode}) {
    final normalized = value.trim();
    final nextOrderType = (orderTypeCode ?? '').trim().isEmpty ? this.orderTypeCode : orderTypeCode!.trim();
    if (normalized.isEmpty || (normalized == statusCode && nextOrderType == this.orderTypeCode)) return this;
    return LoadedQuote(
      id: id,
      quoteNo: quoteNo,
      statusCode: normalized,
      input: input,
      orderTypeCode: nextOrderType,
      korrekturJson: korrekturJson,
      productFamilyId: productFamilyId,
      resultJson: resultJson,
      sellerOrganizationId: sellerOrganizationId,
      buyerOrganizationId: buyerOrganizationId,
      shipToOrganizationId: shipToOrganizationId,
      quoteNoExternal: quoteNoExternal,
      externalNotes: externalNotes,
      createdAt: createdAt,
      catalogItems: catalogItems,
      catalogVariants: catalogVariants,
      catalogWarnings: catalogWarnings,
    );
  }
}

enum SaveQuoteMode {
  asNew,
  overwrite,
  korrektur;

  String get apiValue {
    switch (this) {
      case SaveQuoteMode.asNew:
        return 'new';
      case SaveQuoteMode.overwrite:
        return 'overwrite';
      case SaveQuoteMode.korrektur:
        return 'korrektur';
    }
  }

  String get label {
    switch (this) {
      case SaveQuoteMode.asNew:
        return 'As New';
      case SaveQuoteMode.overwrite:
        return 'Overwrite';
      case SaveQuoteMode.korrektur:
        return 'Korrektur';
    }
  }
}

/// Korrektur counter of the current order type (quotes.korrektur_json).
int quoteKorrekturNo(Object? korrekturJson, String? orderTypeCode) {
  final value = korrekturJson is Map ? korrekturJson[orderTypeCode ?? ''] : null;
  return value is num && value > 0 ? value.toInt() : 0;
}

List<CalculatorSetContentTab> _restoreSetContentItems(
  List<CalculatorSetContentTab> inputTabs,
  List<CalculatorSetContentTab> resultTabs,
) {
  if (resultTabs.isEmpty) return inputTabs;
  if (inputTabs.isEmpty) return resultTabs;

  CalculatorSetContentItem mergeItem(
    CalculatorSetContentItem resultItem,
    CalculatorSetContentItem savedItem,
  ) {
    final mergedSource = <String, dynamic>{
      ...resultItem.sourceComponent,
      ...savedItem.sourceComponent,
    };
    return resultItem.copyWith(
      catalogVariantId: savedItem.catalogVariantId,
      quantity: savedItem.quantity,
      salesUnitCode: savedItem.salesUnitCode,
      lengthMm: savedItem.lengthMm ?? resultItem.lengthMm,
      enabled: savedItem.enabled,
      raw: {
        ...resultItem.raw,
        if (mergedSource.isNotEmpty) 'source_component': mergedSource,
      },
    );
  }

  bool sameItem(
    CalculatorSetContentItem left,
    CalculatorSetContentItem right,
  ) {
    final leftSegmentId = left.segmentId;
    final rightSegmentId = right.segmentId;
    if (leftSegmentId != null && rightSegmentId != null) {
      return leftSegmentId == rightSegmentId;
    }
    return left.sourceType == right.sourceType &&
        left.catalogItemId == right.catalogItemId &&
        left.catalogVariantId == right.catalogVariantId &&
        left.articleNo == right.articleNo;
  }

  CalculatorSetContentTab restoreTab(int tabIndex) {
    final inputTab = inputTabs[tabIndex];
    final resultTab = resultTabs.firstWhere(
      (tab) => inputTab.moduleRole.isNotEmpty &&
          tab.moduleRole == inputTab.moduleRole,
      orElse: () =>
          resultTabs[tabIndex < resultTabs.length ? tabIndex : 0],
    );
    final matchedSavedIndexes = <int>{};
    final items = <CalculatorSetContentItem>[];

    for (final resultItem in resultTab.items) {
      final savedIndex = inputTab.items.indexWhere(
        (savedItem) => sameItem(resultItem, savedItem),
      );
      if (savedIndex < 0) {
        items.add(resultItem);
        continue;
      }
      matchedSavedIndexes.add(savedIndex);
      items.add(mergeItem(resultItem, inputTab.items[savedIndex]));
    }

    for (var savedIndex = 0; savedIndex < inputTab.items.length; savedIndex++) {
      if (!matchedSavedIndexes.contains(savedIndex)) {
        items.add(inputTab.items[savedIndex]);
      }
    }

    return inputTab.copyWith(items: items);
  }

  return List.generate(inputTabs.length, restoreTab, growable: false);
}

List<CalculatorSetContentTab> _restoreRoofModuleGeometry(
  List<CalculatorSetContentTab> savedTabs,
  List<Map<String, dynamic>> roofModules,
) {
  if (roofModules.isEmpty) return savedTabs;

  if (savedTabs.isEmpty) {
    return [
      for (var index = 0; index < roofModules.length; index++)
        CalculatorSetContentTab(
          id: 'part-${index + 1}',
          label: 'Module ${index + 1}',
          geometryKey: _roofModuleGeometry(roofModules[index]),
          items: const [],
        ),
    ];
  }

  return [
    for (var index = 0; index < savedTabs.length; index++)
      if (index < roofModules.length)
        savedTabs[index].copyWith(
          geometryKey: {
            ..._roofModuleGeometry(roofModules[index]),
            ...savedTabs[index].geometryKey,
          },
        )
      else
        savedTabs[index],
  ];
}

Map<String, dynamic> _roofModuleGeometry(Map<String, dynamic> module) {
  final role = _nullableString(module['role']);
  final width = _intOrNull(module['width_mm']);
  final depth = _intOrNull(module['depth_mm']);
  final covering = _nullableString(
    module['glass_type_code'] ?? module['covering_code'],
  );
  final maxGlassFieldWidth = _intOrNull(
    module['max_glass_field_width_mm'],
  );
  final coveringAllocations = _list(
    module['covering_allocations'] ?? module['coveringAllocations'],
  )
      .map(CalculatorCoveringAllocation.fromJson)
      .where((allocation) =>
          allocation.allocationId.isNotEmpty && allocation.quantity > 0)
      .map((allocation) => allocation.toJson())
      .toList(growable: false);
  final coveringFields = _list(
    module['covering_fields'] ?? module['coveringFields'],
  )
      .map(CalculatorCoveringField.fromJson)
      .where((field) => field.fieldIndex > 0)
      .map((field) => field.toJson())
      .toList(growable: false);
  final manufacturingSplits = _map(
    module['manufacturing_splits'] ?? module['manufacturingSplits'],
  );
  return {
    if (role != null) 'role': role,
    if (width != null && width > 0) 'width_mm': width,
    if (depth != null && depth > 0) 'depth_mm': depth,
    if (covering != null) ...{
      'covering_code': covering,
      'glass_type_code': covering,
    },
    if (coveringAllocations.isNotEmpty)
      'covering_allocations': coveringAllocations,
    if (coveringFields.isNotEmpty)
      'covering_fields': coveringFields,
    if (maxGlassFieldWidth != null && maxGlassFieldWidth > 0)
      'max_glass_field_width_mm': maxGlassFieldWidth,
    if (manufacturingSplits.isNotEmpty)
      'manufacturing_splits': manufacturingSplits,
  };
}

String _staticBeamLengthCalculationMethod(Object? value) {
  final normalized = _string(value);
  return const {'legacy_rounded', 'shortest_sku', 'installed_length'}
          .contains(normalized)
      ? normalized
      : 'legacy_rounded';
}

List<Map<String, dynamic>> _list(dynamic value) {
  if (value is List) {
    return value.whereType<Map>().map((entry) => Map<String, dynamic>.from(entry)).toList();
  }
  return const [];
}

dynamic _visibleLineItems(dynamic value) {
  if (value is Map) return value['items'];
  return value;
}

dynamic _diagnosticItems(dynamic value) {
  if (value is Map) return value['items'];
  return value;
}

Map<String, dynamic> _map(dynamic value) {
  if (value is Map) return Map<String, dynamic>.from(value);
  return const {};
}

Map<String, List<CalculatorOption>> _references(dynamic value) {
  final map = _map(value);
  return map.map((key, entries) {
    final options = entries is List
        ? entries.whereType<Map>().map((entry) => CalculatorOption.fromJson(Map<String, dynamic>.from(entry))).toList()
        : <CalculatorOption>[];
    return MapEntry(key, options);
  });
}

Map<String, List<CalculatorAdditionalHandlingOption>> _additionalHandlingMap(dynamic value) {
  final map = _map(value);
  return map.map((parentId, entries) {
    final options = entries is List
        ? entries
            .whereType<Map>()
            .map((entry) => CalculatorAdditionalHandlingOption.fromJson(Map<String, dynamic>.from(entry)))
            .where((entry) => entry.parentCatalogItemId.isNotEmpty && entry.catalogItemId.isNotEmpty)
            .toList()
        : <CalculatorAdditionalHandlingOption>[];
    options.sort((a, b) => a.sortOrder.compareTo(b.sortOrder));
    return MapEntry(parentId, options);
  });
}

List<String> _stringList(dynamic value) {
  if (value is List) {
    return value
        .map((entry) => '$entry'.trim())
        .where((entry) => entry.isNotEmpty)
        .toList(growable: false);
  }
  if (value is String) {
    return value
        .replaceAll('{', '')
        .replaceAll('}', '')
        .split(RegExp(r'[,;|]'))
        .map((entry) => entry.trim())
        .where((entry) => entry.isNotEmpty)
        .toList(growable: false);
  }
  return const [];
}

bool _boolValue(dynamic value, bool fallback) {
  if (value is bool) return value;
  final normalized = '$value'.trim().toLowerCase();
  if (normalized == 'true' || normalized == '1') return true;
  if (normalized == 'false' || normalized == '0') return false;
  return fallback;
}

num _numOrDefault(dynamic value, num fallback) {
  if (value is num) return value;
  return num.tryParse('$value'.replaceAll(',', '.')) ?? fallback;
}

num? _numOrNull(dynamic value) {
  if (value == null) return null;
  if (value is num) return value;
  return num.tryParse('$value'.replaceAll(',', '.'));
}

String _string(dynamic value) => value == null ? '' : '$value';

String? _nullableString(dynamic value) {
  final text = _string(value).trim();
  return text.isEmpty ? null : text;
}

int? _intOrNull(dynamic value) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  return int.tryParse('$value');
}

int? _lengthOrNull(dynamic value) {
  final length = _intOrNull(value);
  if (length == null || length <= 1) return null;
  return length;
}

String _stableJson(dynamic value) {
  return jsonEncode(_stableValue(value));
}

dynamic _stableValue(dynamic value) {
  if (value is Map) {
    final keys = value.keys.map((entry) => '$entry').toList()..sort();
    return {
      for (final key in keys)
        if (value[key] != null) key: _stableValue(value[key]),
    };
  }
  if (value is List) {
    return value.map(_stableValue).toList();
  }
  return value;
}
