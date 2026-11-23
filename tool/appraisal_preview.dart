import 'package:ecocycle/src/models/appraisal_data.dart';
import 'package:ecocycle/src/screens/customer/appraisal_page.dart';
import 'package:ecocycle/src/services/appraisal_store.dart';
import 'package:ecocycle/src/theme/app_theme.dart';
import 'package:flutter/material.dart';

void main() => runApp(
  MaterialApp(
    theme: AppTheme.light,
    debugShowCheckedModeBanner: false,
    home: Scaffold(
      body: SafeArea(child: AppraisalPage(store: _PreviewStore())),
    ),
  ),
);

class _PreviewStore implements AppraisalStore {
  static const devices = [
    AppraisalCatalogItem(
      referenceId: 486,
      category: 'Smartphone',
      brand: 'Apple',
      model: 'iPhone 12',
      capacity: '128GB',
      tradeInReferenceRm: 500,
    ),
    AppraisalCatalogItem(
      referenceId: 1094,
      category: 'Smartphone',
      brand: 'Oppo',
      model: 'Reno 10 5G',
      capacity: '256GB',
      tradeInReferenceRm: 360,
    ),
    AppraisalCatalogItem(
      referenceId: 850,
      category: 'Smartphone',
      brand: 'Samsung',
      model: 'S23',
      capacity: '128GB',
      tradeInReferenceRm: 540,
    ),
    AppraisalCatalogItem(
      referenceId: 2547,
      category: 'Smartphone',
      brand: 'Xiaomi',
      model: '13',
      capacity: '128GB',
      tradeInReferenceRm: 410,
    ),
    AppraisalCatalogItem(
      referenceId: 1758,
      category: 'Tablet',
      brand: 'Oppo',
      model: 'Pad 2',
      capacity: '256GB',
      tradeInReferenceRm: 350,
    ),
  ];

  @override
  Future<List<String>> brands(String category) async => devices
      .where((device) => device.category == category)
      .map((device) => device.brand)
      .toSet()
      .toList();

  @override
  Future<List<String>> models({
    required String category,
    required String brand,
    required String query,
  }) async => devices
      .where((device) => device.category == category && device.brand == brand)
      .map((device) => device.model)
      .where(
        (model) => model.toLowerCase().contains(query.trim().toLowerCase()),
      )
      .toSet()
      .toList();

  @override
  Future<List<AppraisalCatalogItem>> variants({
    required String category,
    required String brand,
    required String model,
  }) async => devices
      .where(
        (device) =>
            device.category == category &&
            device.brand == brand &&
            device.model == model,
      )
      .toList();

  @override
  Future<AppraisalRecord> savedAppraisal(String id) async =>
      throw StateError('No saved estimates in this preview');
  @override
  Future<List<AppraisalRecord>> recent({int limit = 5, int offset = 0}) async =>
      [];

  @override
  Future<AppraisalRecord> preview(AppraisalSubmission submission) =>
      submit(submission);

  @override
  Future<AppraisalRecord> submit(AppraisalSubmission submission) async {
    final device = submission.device;
    final needsReview =
        !submission.answers.unlocked ||
        submission.answers.screenCondition == 'cracked' ||
        submission.answers.screenCondition == 'not_working' ||
        submission.answers.bodyCondition == 'cracked' ||
        !submission.answers.coreFunctionsOk ||
        submission.answers.issues.isNotEmpty;
    return AppraisalRecord(
      appraisalId: 'preview',
      deviceName: device.displayName,
      status: needsReview ? 'manual_review' : 'estimated',
      estimatedPrice: needsReview
          ? null
          : (device.tradeInReferenceRm * 0.85).roundToDouble(),
      finalPrice: null,
      referencePrice: device.tradeInReferenceRm,
      grade: needsReview ? null : 'B',
      factor: needsReview ? null : 0.85,
      ruleVersion: 1,
      appraisedAt: DateTime(2026, 10, 10),
      adminNote: null,
    );
  }
}
