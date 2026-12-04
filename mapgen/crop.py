"""Cut the generic, unbranded cells out of the texture atlases into standalone tileable PNGs."""
import os
from PIL import Image

SRC = r"C:\Users\Julian\Downloads\toyiko models\textures"
OUT = os.path.join(os.path.dirname(__file__), "tex")
os.makedirs(OUT, exist_ok=True)

I = 6  # inset to avoid atlas bleed


def cell(c, r, size=256):
    return (c * size + I, r * size + I, (c + 1) * size - I, (r + 1) * size - I)


JOBS = {
    # --- facades (upper floors) ---
    "f_warmoffice": ("tok_atlas_city_3.png", cell(0, 0)),
    "f_stonewin": ("tok_atlas_city_3.png", cell(1, 0)),
    "f_officeglass": ("tok_atlas_city_3.png", cell(3, 1)),
    "f_whitebands": ("tok_atlas_city_3.png", cell(2, 2)),
    "f_litbands": ("tok_atlas_city_3.png", cell(3, 2)),
    "f_columns": ("tok_atlas_city_3.png", cell(3, 3)),
    "f_glassgrid": ("tok_atlas_city_3.png", cell(0, 3)),
    "f_concwin": ("tok_atlas_city_1.png", cell(1, 0)),
    "f_curtains": ("tok_atlas_city_1.png", cell(2, 0)),
    "f_balcony": ("tok_atlas_city_1.png", cell(3, 0)),
    "f_darkslits": ("tok_atlas_city_1.png", cell(1, 1)),
    "f_pillarslit": ("tok_atlas_city_2.png", cell(0, 0)),
    "f_darkglass": ("tok_atlas_city_2.png", cell(2, 0)),
    "f_panels": ("tok_atlas_city_2.png", cell(3, 0)),
    "f_yellowglass": ("tok_atlas_city_2.png", cell(2, 1)),
    "f_blackwin": ("tok_atlas_city_2.png", cell(3, 1)),
    "f_oldstone": ("tok_atlas_city_2.png", cell(3, 2)),
    "f_tilewall": ("tok_atlas_city_2.png", cell(1, 2)),
    "f_tealwin": ("tok_atlas_city_2.png", cell(2, 3)),
    "f_apartment": ("tok_atlas_city_4.png", cell(3, 3)),
    "f_glassoffice2": ("tok_atlas_city_4.png", cell(2, 2)),
    "f_building01": ("tok_building_01_df.png", None),
    "f_hosha01": ("tok_building_hosha01_df.png", None),
    "f_plaincream": ("tok_building_hosha02_df.png", None),
    "f_darkpanel": ("tok_building_hosha03_dfa.png", None),
    "f_nightwin": ("tok_building_iluminated_01_df.png", None),
    "f_paleglass": ("tok_building_yokoso_top_df.png", None),
    "f_shinjuku": ("tok_tile_shinjuku_df.png", None),
    "f_shinjuku2": ("tok_tile_shinjuku02_df.png", None),
    "f_marble": ("tok_tile_marblewall_df.png", None),
    "f_set01a": ("tok_atlas_buildings_set01_df.png", (3, 3, 125, 125)),
    "f_set01b": ("tok_atlas_buildings_set01_df.png", (131, 3, 253, 125)),
    "f_set01c": ("tok_atlas_buildings_set01_df.png", (3, 131, 125, 253)),
    "f_set01d": ("tok_atlas_buildings_set01_df.png", (131, 131, 253, 253)),
    "f_bluetower": ("tok_atlas_bridge_df.png", (4, 4, 316, 300)),
    # --- storefronts (ground floor) ---
    "s_cafe": ("tok_atlas_city_2.png", cell(0, 2)),
    "s_bookshop": ("tok_atlas_city_2.png", cell(0, 3)),
    "s_bank": ("tok_atlas_city_2.png", cell(3, 3)),
    "s_lobby": ("tok_atlas_city_2.png", (518, 262, 762, 500)),
    "s_clothes1": ("tok_atlas_city_4.png", (4, 4, 170, 112)),
    "s_clothes2": ("tok_atlas_city_4.png", (174, 4, 338, 112)),
    "s_clothes3": ("tok_atlas_city_4.png", (176, 226, 338, 338)),
    "s_clothes4": ("tok_atlas_city_4.png", (342, 342, 508, 446)),
    "s_office": ("tok_atlas_city_1.png", (262, 518, 504, 640)),
    "s_lanterns": ("tok_atlas_city_1.png", (892, 330, 1020, 456)),
    # --- signs / ads (generic, no brands or faces) ---
    "a_redsun": ("tok_atlas_city_4.png", (4, 516, 66, 704)),
    "a_yellowv": ("tok_atlas_city_4.png", (68, 516, 130, 704)),
    "a_enjoy": ("tok_atlas_city_4.png", (258, 516, 418, 586)),
    "a_sumo": ("tok_atlas_city_4.png", (258, 588, 418, 656)),
    "a_sakura": ("tok_atlas_city_4.png", (420, 516, 508, 626)),
    "a_red": ("tok_atlas_city_4.png", (420, 726, 508, 796)),
    "rs_parking": ("tok_atlas_city_2.png", (258, 772, 330, 846)),
    "rs_stop": ("tok_atlas_city_2.png", (432, 944, 508, 1020)),
    "rs_noU": ("tok_atlas_city_2.png", (432, 846, 508, 922)),
    "rs_tomare": ("tok_atlas_city_4.png", (742, 120, 812, 200)),
    "rs_nogo": ("tok_atlas_city_4.png", (786, 176, 864, 254)),
    "rs_walk": ("tok_atlas_city_4.png", (784, 40, 864, 126)),
    "rs_bluesign": ("tok_atlas_city_1.png", (382, 772, 504, 892)),
    "rs_expwy": ("tok_harbourbuildings_df.png", (218, 342, 506, 486)),
    # --- ground ---
    "g_asphalt": ("tok_tile_asphalt_df.png", None),
    "g_asphaltlight": ("tok_tile_sidewalk_highway_df.png", (0, 0, 512, 470)),
    "g_zebra": ("tok_cross_sidewalk_ginza_df.png", (524, 520, 1012, 1016)),
    "g_herring": ("tok_cross_sidewalk_ginza_df.png", (514, 2, 1022, 468)),
    "g_sidewalk": ("tok_tile_sidewalk_ginza_df.png", None),
    "g_sidewalk2": ("tok_tile_ground_ginza_df.png", None),
    "g_slabs": ("tok_tile_corner_streetwalk_df.png", None),
    "g_bigslabs": ("tok_tile_park_sidewalk01_df.png", None),
    "g_concrete": ("tok_tile_concrete_highways_df.png", None),
    "g_concrete2": ("tok_tile_concrete02_df.png", None),
    "g_whiteconc": ("tok_tile_whiteconcreteb_df.png", None),
    "g_grass": ("tok_tile_grass_01_df.png", None),
    "g_parkgrass": ("tok_tile_park_grass01_df.png", None),
    "g_soil": ("tok_tile_park_soil01_df.png", None),
    "g_hedge": ("tok_tile_hedge.png", None),
    "g_stonewall": ("tok_tile_park_stone01_df.png", None),
    "g_brick": ("tok_tile_brick01_df.png", None),
    "g_wood": ("tok_tile_park_roof01_df.png", None),
    "g_bark": ("tok_tile_park_tree02_df.png", None),
    "g_parkingdiag": ("tok_tile_asphalt_drail09_df.png", None),
    "g_warehouseasph": ("tok_tile_asphalt_warehouse_df.png", None),
    "g_rubble": ("tok_tile_rubble_df.png", None),
    "g_redstripes": ("tok_tile_asphalt_redstripes_df.png", None),
    "g_yellowstripes": ("tok_tile_stripes_yellow_df.png", None),
    # --- highway / harbour / misc ---
    "h_soundwall": ("tok_tile_highwayfencehi_df.png", (0, 0, 512, 410)),
    "h_lowwall": ("tok_tile_highwayfencelow_df.png", (0, 0, 256, 120)),
    "h_girder": ("tok_highway_df.png", (0, 0, 1024, 500)),
    "h_hazard": ("tok_highway_df.png", (398, 506, 754, 850)),
    "h_concrete": ("tok_highway_df.png", (4, 506, 392, 846)),
    "w_corrugated": ("tok_harbourbuildings_df.png", (2, 2, 400, 88)),
    "w_windows": ("tok_harbourbuildings_df.png", (2, 96, 400, 176)),
    "w_bluedoor": ("tok_harbour_warehouse_df.png", (3, 163, 216, 331)),
    "w_container": ("tok_harbour_warehouse_df.png", (320, 115, 509, 275)),
    "w_tarp": ("tok_harbour_warehouse_df.png", (291, 285, 509, 509)),
    "w_crane": ("tok_harbour_crane_df.png", (100, 4, 500, 180)),
    "w_containers": ("tok_harbour_ship_df.png", (0, 540, 760, 760)),
    "w_metalfloor": ("tok_harbour_metalfloor02_df.png", None),
    "t_train": ("tok_train_df.png", (0, 28, 256, 116)),
    "l_ledpanel": ("tok_tile_lightpannel_patterns_df.png", (0, 128, 512, 250)),
    "l_vertlines": ("tok_tile_lightpannel_patterns_df.png", (0, 0, 512, 124)),
    "x_fence": ("tok_tile_fence01_dfa.png", None),
    "x_ginzafence": ("tok_tile_ginza_fence_dfa.png", None),
    "x_barrier": ("tok_tile_barrierb_fence_dfa.png", None),
    "x_leaves": ("tok_top_trees_dfa.png", (0, 0, 256, 256)),
    "x_leavesautumn": ("tok_top_trees_dfa.png", (256, 0, 512, 256)),
}

for name, (src, box) in JOBS.items():
    im = Image.open(os.path.join(SRC, src))
    im = im.convert("RGBA")
    if box:
        im = im.crop(box)
    # keep alpha only where the source really has it
    if not name.startswith("x_"):
        im = im.convert("RGB")
    im.save(os.path.join(OUT, name + ".png"))
print(len(JOBS), "textures written to", OUT)

