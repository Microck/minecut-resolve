"""Block names the model learns, and how the game's own names map onto them."""

KINDS = [
    "Coal ore", "Iron ore", "Gold ore", "Diamond ore", "Redstone ore", "Lapis ore", "Emerald ore", "Quartz ore",
    "Stone", "Dirt", "Sand", "Gravel", "Clay", "Netherrack", "Obsidian", "Ice",
    "Log", "Planks", "Leaves", "Plant", "Bricks", "Glass", "Wool or concrete", "Torch", "Furniture", "Other",
    "Copper ore", "Ancient debris",
]
INDEX = {name: i for i, name in enumerate(KINDS)}

# First match wins, so the specific names come before the general ones.
RULES = [
    ("Coal ore", ("coal_ore",)), ("Iron ore", ("iron_ore",)), ("Gold ore", ("gold_ore",)), ("Diamond ore", ("diamond_ore",)),
    ("Redstone ore", ("redstone_ore",)), ("Lapis ore", ("lapis_ore",)), ("Emerald ore", ("emerald_ore",)), ("Quartz ore", ("quartz_ore",)),
    ("Copper ore", ("copper_ore",)), ("Ancient debris", ("ancient_debris",)),
    ("Torch", ("torch", "lantern")),
    ("Glass", ("glass",)), ("Obsidian", ("obsidian",)), ("Netherrack", ("netherrack", "nylium")),
    ("Leaves", ("leaves",)),
    ("Furniture", ("crafting_table", "furnace", "chest", "_bed", "lectern", "barrel", "smoker", "bookshelf", "anvil", "loom", "composter", "_table", "grindstone", "stonecutter", "jukebox", "cauldron", "brewing", "shulker_box")),
    ("Plant", ("grass_plant", "tall_grass", "fern", "wheat", "potato", "carrot", "beetroot", "sugar_cane", "bamboo", "vine", "sapling", "mushroom", "bush", "dandelion", "poppy", "tulip", "orchid", "allium", "azure", "oxeye", "cornflower", "lily", "lilac", "peony", "rose", "sunflower", "melon", "pumpkin", "cactus", "kelp", "seagrass", "roots", "sprouts", "seeds", "cocoa", "nether_wart", "fungus")),
    ("Bricks", ("brick", "chiseled", "polished", "quartz", "purpur", "prismarine", "terracotta")),
    ("Wool or concrete", ("wool", "concrete", "carpet")),
    ("Log", ("_log", "_wood", "_stem", "hyphae")),
    ("Planks", ("planks", "oak_", "birch_", "spruce_", "jungle_", "acacia_", "crimson_", "warped_", "ladder", "scaffolding")),
    ("Dirt", ("dirt", "grass_block", "podzol", "grass_path", "farmland", "mycelium", "soul_s")),
    ("Sand", ("sand",)), ("Gravel", ("gravel",)), ("Clay", ("clay",)), ("Ice", ("ice", "snow")),
    ("Stone", ("stone", "andesite", "diorite", "granite", "basalt", "magma_block")),
]
# Names in the use_item counter that end up as a block in the world.
NOT_PLACED = ("pickaxe", "_axe", "shovel", "_hoe", "sword", "bow", "bucket", "shears", "bread", "stew", "egg", "boat", "minecart", "bone_meal", "flint", "potion", "pearl", "beef", "pork", "mutton", "chicken", "rabbit", "salmon", "cod", "apple", "cookie", "shield", "trident", "fishing", "map", "book_", "writable", "written", "firework", "armor", "helmet", "chestplate", "leggings", "boots", "snowball", "name_tag", "lead", "compass", "dye", "ink", "milk", "honey_bottle", "glass_bottle", "dried_kelp", "carrot_on", "eye", "charge", "spyglass", "rotten", "melon_slice", "berries", "slime_ball", "baked", "crossbow", "elytra", "_book", "saddle", "frame", "painting", "string", "redstone")


def kind(name):
    if name == "grass":  # 1.16 name for the small plant
        return INDEX["Plant"]
    for label, parts in RULES:
        if any(part in name for part in parts):
            return INDEX[label]
    return INDEX["Other"]


def placed(name):
    # Food crops double as seeds; only count things that are clearly set down as a block.
    return not any(part in name for part in NOT_PLACED)
