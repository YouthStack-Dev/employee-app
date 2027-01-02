import '../models/food_timeline_model.dart';
import 'food_service.dart';

/// Reconciles each `PENDING` gateway refund in [refunds] through the
/// employee-owned refund reconcile endpoint. Non-gateway and terminal refunds
/// are left untouched. Returns true when at least one refund transitioned out
/// of `PENDING`, so callers know to refetch booking and refund state.
Future<bool> reconcilePendingGatewayRefunds(
  FoodService foodService,
  Iterable<FoodRefund> refunds,
) async {
  final pending = refunds
      .where(
        (refund) =>
            (refund.id ?? '').trim().isNotEmpty &&
            (refund.refundType ?? '').trim().toUpperCase() == 'GATEWAY' &&
            (refund.status ?? '').trim().toUpperCase() == 'PENDING',
      )
      .toList(growable: false);
  if (pending.isEmpty) return false;
  final changed = await Future.wait(
    pending.map((refund) async {
      final result = await foodService.reconcileRefund(
        refundId: refund.id!.trim(),
      );
      if (result['success'] != true || result['data'] is! FoodRefund) {
        return false;
      }
      final updated = result['data'] as FoodRefund;
      final status = (updated.status ?? '').trim().toUpperCase();
      return status.isNotEmpty && status != 'PENDING';
    }),
  );
  return changed.any((result) => result);
}
