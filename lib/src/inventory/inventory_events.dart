/// What the inventory tells the game.
library;

import 'package:just_game_engine/just_game_engine.dart';

/// Fired on the world's event bus when how many of an item the player
/// holds changes.
final class InventoryItemChangedEvent extends GameEvent {
  /// The event for [itemId], whose quantity went from [previousQuantity] to
  /// [newQuantity].
  InventoryItemChangedEvent({
    required this.itemId,
    required this.previousQuantity,
    required this.newQuantity,
  });

  /// The item, as the game names it (`InventoryItem.id`).
  final String itemId;

  /// The quantity before the change.
  final int previousQuantity;

  /// The quantity after it.
  final int newQuantity;
}
