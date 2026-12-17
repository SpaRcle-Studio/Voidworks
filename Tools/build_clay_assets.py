"""Generates the look of the clay being modelled (Pottery.as) of the Base mod: Textures/Pottery/*.png, Materials/Pottery/*.mat

    python Tools/build_clay_assets.py"""

import os

import numpy as np
from PIL import Image

from build_knapping_assets import Material, Mix, Noise, RESOURCES


def WetClay():
    """(color, roughness): wet spots are darker and shine"""
    wet = np.clip((Noise(31, 2, 12, 1.2) - 0.35) * 2.2, 0.0, 1.0)
    color = Mix((132, 85, 60), (112, 70, 49), wet)
    grain = Noise(32, 20, 180, 0.6)
    color = color * (0.9 + 0.2 * grain[..., None])
    sand = np.clip((Noise(33, 90, 250, 0.1) - 0.76) * 9.0, 0.0, 1.0)
    return color + 34.0 * sand[..., None], 0.6 - 0.2 * wet + 0.1 * grain


def RawClay():
    """A modelled thing before the fire: lighter than the wet clay, dull"""
    dry = Noise(34, 2, 10, 1.2)
    color = Mix((146, 98, 72), (170, 120, 92), dry) * (0.92 + 0.16 * Noise(32, 20, 180, 0.6)[..., None])
    sand = np.clip((Noise(33, 90, 250, 0.1) - 0.76) * 9.0, 0.0, 1.0)
    return color + 26.0 * sand[..., None], 0.82 + 0.1 * dry


def FiredClay():
    """Orange where the fire was hot, with the gray clouds of smoke"""
    heat = Noise(35, 1, 8, 1.2)
    color = Mix((158, 84, 52), (186, 108, 68), heat) * (0.93 + 0.14 * Noise(36, 20, 180, 0.6)[..., None])
    smoke = np.clip((Noise(37, 1, 5, 1.0) - 0.6) * 3.0, 0.0, 1.0) * 0.6
    color = color * (1.0 - smoke[..., None]) + np.array((66, 52, 46)) * smoke[..., None]
    return color, 0.66 + 0.16 * Noise(38, 3, 60, 0.8)


def Build():
    folder = os.path.join(RESOURCES, "Textures", "Pottery")
    os.makedirs(folder, exist_ok=True)
    for name, material, surface, specular in (("wet_clay", "WetClay", WetClay, 0.5), ("raw_clay", "RawClay", RawClay, 0.25), ("fired_clay", "FiredClay", FiredClay, 0.35)):
        color, roughness = surface()
        Image.fromarray(np.clip(color, 0, 255).astype(np.uint8)).save(os.path.join(folder, name + ".png"))
        orm = np.stack([np.ones_like(roughness), roughness, np.zeros_like(roughness)], axis=2) * 255.0
        Image.fromarray(np.clip(orm, 0, 255).astype(np.uint8)).save(os.path.join(folder, name + "_orm.png"))
        Material(material, [("specular", "Float", specular)],
                 [("diffuse", f"Voidworks/Textures/Pottery/{name}.png"), ("ORM", f"Voidworks/Textures/Pottery/{name}_orm.png")], "Pottery")


if __name__ == "__main__":
    Build()
