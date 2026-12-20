class DeviceBudget {
  const DeviceBudget({
    required this.total,
    required this.available,
    required this.battery,
    required this.charging,
    required this.saving,
    required this.idle,
  });

  final int total, available, battery;
  final bool charging, saving, idle;

  static const gib = 1 << 30;
  bool get recall =>
      !saving &&
      total >= 11 * gib &&
      available >= 5 * gib ~/ 2 &&
      battery >= (charging ? 30 : 50);
  bool get train =>
      recall && idle && (battery > 70 || charging && battery > 30);
}
