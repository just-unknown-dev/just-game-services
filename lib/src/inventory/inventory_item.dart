/// An item the inventory holds.
library;

/// An item a game defines (`InventoryManager.define`): what it is called,
/// and how many the player can hold.
final class InventoryItem {
  /// The item [id], shown to players as [name], of which the player holds
  /// at most [maxStack] (not negative: `InventoryManager.define` refuses
  /// it).
  const InventoryItem({
    required this.id,
    required this.name,
    this.maxStack = defaultMaxStack,
  });

  /// How many of an item the player can hold unless it says otherwise —
  /// and of an item never defined.
  static const int defaultMaxStack = 999999;

  /// What the game's code and the saves call it; one per item.
  final String id;

  /// Its name, as players see it.
  final String name;

  /// The most of it the player can hold.
  final int maxStack;
}
