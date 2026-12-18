"""Generates models and prefabs of the game without mods: Resources/Voidworks/Models/Items/*.obj and Prefabs/Items/*.prefab

    python Tools/build_core_models.py

The origin is the bottom, +Y up, meters."""

import os

import build_site_models as sites
import build_structure_models as building
from build_structure_models import Mesh

RESOURCES = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "Resources", "Voidworks")


def Build():
    building.OUTPUT = os.path.join(RESOURCES, "Models", "Items")
    box = Mesh()
    box.Box((-0.11, 0.0, -0.11), (0.11, 0.22, 0.11), bevel=0.025)
    box.Save("missing")

    sites.PREFABS = os.path.join(RESOURCES, "Prefabs", "Items")
    sites.MODEL_FOLDER = "Items"
    # an item without a description (Items.as)
    sites.Prefab("Missing", 7340032000000000850, [("Box", "missing", "Items/Missing")])


if __name__ == "__main__":
    Build()
