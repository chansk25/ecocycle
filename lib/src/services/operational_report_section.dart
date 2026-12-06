enum ReportGroup {
  collection('Collection & Marketplace'),
  bins('Smart Bins & disposals'),
  rewards('Rewards & vouchers');

  const ReportGroup(this.title);
  final String title;
}

enum OperationalReportSection {
  bookings(
    ReportGroup.collection,
    'bookings',
    'Status of bookings created in period',
    'By booking creation date. Status shows where those bookings stand now.',
  ),
  payments(
    ReportGroup.collection,
    'payments_refunds',
    'Payments and refunds',
    'Payments are grouped by payment date and refunds by refund date. They can relate to different orders.',
  ),
  payouts(
    ReportGroup.collection,
    'buyback_payouts',
    'Collection payments',
    'Accepted offers and paid buybacks cover the selected period. Outstanding payouts show the current balance.',
  ),
  resale(
    ReportGroup.collection,
    'resale_margin',
    'Resale margin',
    'Devices sold and paid for in the selected period. Margin is the sale price less the buyback price and the refurbishment cost.',
  ),
  service(
    ReportGroup.collection,
    'service_quality',
    'Customers and service quality',
    'Customer activity and feedback recorded during the selected period.',
  ),
  outcomes(
    ReportGroup.bins,
    'disposal_outcomes',
    'Disposal outcomes',
    'Current outcomes for real and demo disposals recorded in the selected period.',
  ),
  items(
    ReportGroup.bins,
    'disposal_items',
    'Disposals by item type',
    'The eight most frequently recorded item types across all outcomes. Remaining types are grouped together.',
  ),
  inventory(
    ReportGroup.bins,
    'bin_inventory',
    'Bin inventory · current',
    'Current inventory across all dates. Fill levels and connectivity are measured separately.',
  ),
  sources(
    ReportGroup.bins,
    'disposal_sources',
    'Real records and demo activity',
    'Disposal records by source in the selected period. Demo records represent simulated activity.',
  ),
  qr(
    ReportGroup.bins,
    'qr_activity',
    'QR activity details',
    'QR sessions created during the selected period. A QR authorization alone does not confirm a deposit.',
  ),
  points(
    ReportGroup.rewards,
    'reward_points',
    'How points moved',
    'Points credited, redeemed, reversed and returned in the selected period, including eligible demo awards.',
  ),
  wallets(
    ReportGroup.rewards,
    'vouchers_wallets',
    'Vouchers and wallet balances',
    'Voucher activity uses issue and usage dates. Wallet balances include the full account history.',
  );

  const OperationalReportSection(
    this.group,
    this.slug,
    this.title,
    this.description,
  );
  final ReportGroup group;
  final String slug, title, description;
}
