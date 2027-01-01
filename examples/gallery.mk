# The gallery: one line per image that `make animation` renders. Each line is
#     $(call gallery,IMAGE,EXAMPLE[,EXTRA PREREQUISITES])
# and renders out/IMAGE.png with examples/EXAMPLE.mojo, then compresses it.
# Add an example's image here, not in the Makefile. The Makefile keeps only
# the few recipes that need other steps, such as written credits.

$(call gallery,spin,spin)
$(call gallery,cube,cube)
$(call gallery,cubes,cubes)
# Two frames, perspective-correct and affine, of the same prepared triangles.
$(call gallery,uv,uv)
# A checkerboard cube: scene graph, culling, depth, uv and sampling together.
$(call gallery,textured,textured)
# Translucent panes over a solid cube: blending, sorting and linear light.
$(call gallery,glass,glass)
# A receding floor, half mipmapped and half not: minification and aliasing.
$(call gallery,floor,floor)
# Three colored lamps on a coarse sphere: many lights, and per-fragment shading.
$(call gallery,lamps,lamps)
$(call gallery,rotations,rotations)
$(call gallery,cameras,ortho)
$(call gallery,geometry,geometry)
$(call gallery,instances,instances)
$(call gallery,raycast,raycast)
$(call gallery,curves,curves)
$(call gallery,keyframes,keyframes)
$(call gallery,skinning,skinning)
$(call gallery,phong,phong)
$(call gallery,fog,fog)
$(call gallery,culling,culling)
$(call gallery,clipping,clipping)
$(call gallery,gpu_backend,gpu_backend)
$(call gallery,exposure,exposure)
$(call gallery,model,model,assets/cube.obj)
$(call gallery,math,orbit)
$(call gallery,units,clock)
$(call gallery,chain,chain)
$(call gallery,additive,additive)
$(call gallery,normals,normals)
$(call gallery,fragments,fragments)
$(call gallery,coverage,edges)
$(call gallery,lines,lines)
# A grid, the axes, a box around a cube and a second camera's frustum.
$(call gallery,helpers,outlines)
# A split screen: two viewports and two scissors drawing into one target.
$(call gallery,split,split)
# A chrome ball under a sky, reflecting a cube camera's view of two boxes.
$(call gallery,mirror,mirror)
# Ten spheres from chalk to mirror and from dielectric to metal, under a sky.
$(call gallery,physical,physical)
$(call gallery,sprites,sprites)
$(call gallery,stereo,stereo)
$(call gallery,television,television)
# A cube's shadow swings across a floor as a directional lamp orbits.
$(call gallery,shadows,shadows)
# A ribbon eight pixels wide, drawn as triangles, turns with a box.
$(call gallery,wide,wide)
# Bloom and a vignette over a dark knot and two emissive spheres.
$(call gallery,postprocessing,bloom)
# Translate handles on a cube, redrawn as the camera orbits.
$(call gallery,controls,gizmo)
# A scene written as three.js JSON and read back before it is drawn.
$(call gallery,scenejson,json_scene)
# A knot written to glTF and read back before it is drawn.
$(call gallery,exporters,reloaded)
# A glass sphere refracts three colored boxes.
$(call gallery,transmission,gem)
# Distance from a point, packed into the color of a sphere.
$(call gallery,distance,distance)
# Three cubes in fog. The middle material has fog turned off.
$(call gallery,unfogged,unfogged)
# A float color attachment above a normal attachment.
$(call gallery,targets,targets)
# Sheen, iridescence and anisotropy on three spheres.
$(call gallery,layers,layers)
# A node graph tints a sphere and pushes its vertices.
$(call gallery,nodes,graph)
# Clearcoat bands and a specular color map on two spheres.
$(call gallery,coats,coats)
# A metal ball whose sky was written as scene JSON and read back.
$(call gallery,environment,skyjson)
# Preetham's daylight sky, with the sun crossing above a sphere.
$(call gallery,sky,daylight)
# One box, a different material on each face.
$(call gallery,faces,faces)
# The Utah teapot, from the geometry addons.
$(call gallery,teapot,utah)
# Two metaballs joined by marching cubes.
$(call gallery,blobs,blobs)
# A morph flip-book beside a gyroscope.
$(call gallery,animated,flipbook)
# A ripple field computed one step a frame.
$(call gallery,computation,ripples)
# A light map that gathers a walking lamp.
$(call gallery,lightmap,baked)
# An SVG drawing of an icosahedron and a box, filled into a PNG.
$(call gallery,svg,diagram)
# An LDraw model loaded from the parts library.
$(call gallery,models,bricks,assets/ldraw/scene.mpd)
# A height field from simplex noise.
$(call gallery,mathaddons,terrain)
# An override material, refused by the middle sphere.
$(call gallery,hooks,override)
# An inflated knob on a turning sphere.
$(call gallery,sculptor,clay)
# Voronoi cells on a turning sphere.
$(call gallery,tslfunctions,cells)
# A cloud of Gaussian splats.
$(call gallery,gaussian,cloud)
# Bounced light in a colored corner.
$(call gallery,vxgi,bounce)
# A low sun and its two shadow cascades.
$(call gallery,lighting,sunlight)
# A vase skinned through loft sections.
$(call gallery,lofts,vase)
# A tree grown from a seed.
$(call gallery,generators,sapling)
# Points stepped by a compute kernel.
$(call gallery,computenodes,particles)
# A small building model, cut away above its ground floor.
$(call gallery,building-model,building_model)
# The cells of a cell complex, pulled apart.
$(call gallery,building-topology,room_cells)
# A tower read back from its IFC file.
$(call gallery,ifc-exchange,exchange)
# A seeded tower as a building model.
$(call gallery,procedural-towers,towers)
# A furnished floor of homes, cut away.
$(call gallery,floor-plans-and-interiors,interiors)
# A tower frame swaying in its first mode.
$(call gallery,frame-analysis,frame_modes)
# A plate bending under a pressure.
$(call gallery,shell-analysis,plate)
# Rooms through a summer day, by temperature.
$(call gallery,building-energy,heat)
# The lowest modes of a chain of springs.
$(call gallery,numerics,spring_modes)
# An Alcubierre warp bubble: energy density, null energy condition, expansion.
$(call gallery,warp-drive,warp_drive)
# The sky from inside an Alcubierre bubble at 1, 3 and 6 times c.
$(call gallery,warp-view,warp_view)
# The ring of negative energy around a warp bubble, turning.
$(call gallery,warp-surface,warp_surface)
# A warp bubble crossing the frame: energy and momentum density.
$(call gallery,warp-bubble,warp_bubble)
$(call gallery,femur,femur)
$(call gallery,tibia,tibia)
$(call gallery,fibula,fibula)
$(call gallery,patella,patella)
$(call gallery,knee,knee)
$(call gallery,muscles,muscles)
$(call gallery,leg,leg)
$(call gallery,legs,legs)
$(call gallery,foot,foot)
$(call gallery,limb,limb)
$(call gallery,vessels,vessels)
$(call gallery,lymph,lymph)
$(call gallery,nerves,nerves)
$(call gallery,integument,integument)
# The lower body: the pelvis, both legs and both feet, with skin and without.
$(call gallery,pelvis,pelvis)
# A body below the neck, arms included, with skin and without.
$(call gallery,torso,torso)
# An arm and its hand, with skin and without.
$(call gallery,arm,arm)
# A hand and its fingers, with skin and without.
$(call gallery,hand,hand)
# A neck and a head, with skin and without.
$(call gallery,head,head)
$(call gallery,water,water,assets/pebbles.jpg)
# A lone tree with a lobed crown in wind-bent grass, with groves, cliffs and mountains.
$(call gallery,meadow,meadow)
# Gusts sweep across the meadow and bend the tall grass, in a seamless loop.
$(call gallery,meadow-wind,meadow_wind)
# Houses of brick, fieldstone, timber framing and boards on the meadow,
# beside a pond of still water.
$(call gallery,village,village,assets/pebbles.jpg)
# A player walks, runs and jumps through the village by a scripted gamepad,
# among people and animals, seen by a third-person camera.
$(call gallery,village_walk,village_walk,assets/pebbles.jpg)
# A player locks on to the bandits of the village, guards, cuts, dodges,
# and makes the rising edge and the whirlwind, by a scripted gamepad.
$(call gallery,village_combat,village_combat,assets/pebbles.jpg)
# A party of the village fights the Stone Warden by a scripted gamepad: red
# zones spread on the ground before each of the giant's swings.
$(call gallery,village_raid,village_raid,assets/pebbles.jpg)
# Six fighters, one for each fighting style, punch, cut, chop, smash, cast
# and shoot in a row.
$(call gallery,fighting_styles,fighting_styles)
# The village's houses as the game draws them: the street, a framed house,
# the brick house, and a player inside the stone cottage.
$(call gallery,village_houses,village_houses,assets/pebbles.jpg)
# The village from the trail in four weathers: clear, overcast, rain and
# fog.
$(call gallery,village_weather,village_weather,assets/pebbles.jpg)
# The village at five in the afternoon, at sunset, and at night, outside a
# lit house and in its hall.
$(call gallery,village_day,village_day,assets/pebbles.jpg)
# Every procedural animal, one to a tile, turning.
$(call gallery,animals,animals)
# A wolf walks one stride, re-meshed in each pose.
$(call gallery,walk,walk)
# Game mode beside engineering mode, at real size and walking speed.
$(call gallery,animal_anatomy,animal_anatomy)
$(call gallery,game_humanoid,game_humanoid)
$(call gallery,hairstyles,hairstyles)
# The same woman in every style as a game humanoid: the hair is its shell alone.
$(call gallery,game_hairstyles,game_hairstyles)
$(call gallery,genomes,genomes)
$(call gallery,family,family)
# Three people dressed from the skin out walk: cloth, mail, plate, a cloak and a sword.
$(call gallery,armory,armory)
# Eight people of eight callings, each of a genome and an outfit picked by a seed.
$(call gallery,crowd,crowd)
# Seven callings as a man and a woman each: hats and helmets, furs, robes and
# plate of many metals, with hair cards moving as they walk.
$(call gallery,archetypes,archetypes)
# Eight heads, each in a hat or a helmet shaped round it, over hair cards.
$(call gallery,headwear,headwear)
# Ten surcoats, one in each dye pattern: party, quartered and charged.
$(call gallery,heraldry,heraldry)
# Eight people in the tailor's shirts, bodices, skirts, coats and gowns.
$(call gallery,tailoring,tailoring)
# Nine people, each in one design woven or embroidered over the dyes.
$(call gallery,designs,designs)
# Five people whose cloth shows its character: frills, fur, folds and leather.
$(call gallery,fabrics,fabrics)
# Two forest outlaws in hoods and hood capes, with longbows and quivers.
$(call gallery,outlaws,outlaws)
# Eight people in four kits of plate and mail, each kit on a man and a woman.
$(call gallery,plate_and_mail,plate_and_mail)
$(call gallery,talking,talking)
$(call gallery,expressions,expressions)
# The CPU fallback upscaler beside the full-size render. It is not DLSS, and no image of it is tracked.
$(call gallery,streamline,streamline)
# Three tomatoes, scanned as 445,409 Gaussian splats, with the camera circling.
$(call gallery,tomatoes,tomatoes,assets/tomatoes/tomatoes.v4.spz)
# A pad of the web backend in one fixed state: sticks, triggers and buttons.
$(call gallery,gamepad,gamepad)
# A building model fitted to a scan of a two-story room, turning.
$(call gallery,scanned-buildings,building_scan)
# A demonstration site of splats on a hillside, cut into parts, with a copy of
# its largest part beside it, drawn with levels of detail on every core.
$(call gallery,scan-parts,scan_parts)
# An Ellingham diagram computed from the NASA data in the chemistry catalog.
$(call gallery,ellingham,ellingham)
# Predominance maps: Ti-O-Cl at 1000 K, and the Fe-O-C Baur-Glaessner map.
$(call gallery,predominance,predominance)
# The requirements of each Kroll step and the windows where they all hold.
$(call gallery,process-windows,process_windows)
# Anodized titanium colors from thin-film interference, 0 to 120 V.
$(call gallery,anodizing,anodizing)
# The Kroll route as a loop, with the flows the flowsheet solver settles on.
$(call gallery,kroll-loop,kroll_loop)
# Diamond and graphite read from CIF text, turning side by side.
$(call gallery,crystal,crystal)
# Wijnendale Castle from the air in autumn, under the sun of 19 October 2026.
$(call gallery,wijnendale,wijnendale)
# The castle each hour of 19 October, with the donjon's shadow turning.
$(call gallery,wijnendale-simulation,wijnendale_simulation,assets/pebbles.jpg)
# The castle in mountains, woods and lakes, beside a scanned church when the
# scan is cached.
$(call gallery,wijnendale-landscape,wijnendale_landscape,assets/pebbles.jpg)
# The castle scanned by 24 virtual cameras, drawn as its splats.
$(call gallery,wijnendale-scan,wijnendale_scan)
# A head phantom through DICOM files, ray cast with a cutaway, and one axial
# slice with labels and a measurement.
$(call gallery,medical-imaging,medical_imaging)
# A synthetic PET in SUV fused over the head phantom CT, with a lesion
# labeled, measured and outlined.
$(call gallery,fusion,fusion)
# A synthetic diffusion MRI of the head phantom: a scan at b = 1000, the ADC
# map with a lesion of restricted diffusion, and a computed image at b = 2000.
$(call gallery,diffusion,diffusion)
# A synthetic CT perfusion of a stroke in the head phantom: the CBF and
# Tmax maps, and the ischemic core and the tissue at risk over the scan.
$(call gallery,perfusion,perfusion)
# A synthetic angiogram of a vessel tree, a blob and a plate, projected,
# beside the projection of its Frangi vesselness.
$(call gallery,vesselness,vesselness)
# A synthetic five-beam dose over the head phantom CT, with isodose lines,
# and the dose-volume histograms of a target and an organ at risk.
$(call gallery,radiotherapy,radiotherapy)
# A lesion that grows between two scans of the head phantom: the second
# scan registered onto the first, both outlines and the longest diameters.
$(call gallery,longitudinal,longitudinal)
# An ideal peptide of a helix, a loop and a strand: its cartoon ribbon, and
# its excluded surface colored by element and by hydropathy.
$(call gallery,molecule,molecule)
# The helical wheels of magainin 2 and of a designed peptide of leucine and
# lysine, with their hydrophobic moments.
$(call gallery,helical-wheel,helical_wheel)
# The neighbor-joining tree of a synthetic outbreak in three wards, rooted at
# its midpoint, with each patient named.
$(call gallery,phylogeny,phylogeny)
# A synthetic predicted model: its ribbon and excluded surface colored by
# pLDDT in the four bands of the AlphaFold database.
$(call gallery,predicted,predicted)
# A steel cantilever of tetrahedra bent by a tip load, drawn 40 times its
# deflection and colored by von Mises stress.
$(call gallery,tetrahedral-fem,tetrahedral_fem)
# A soft block indented by two fifths of its thickness: the linear solve
# beside the Neo-Hookean solve, colored by von Mises stress.
$(call gallery,indentation,indentation)
# The Kaplan-Meier curves of the 6-MP leukemia trial of 1963, drug and
# placebo, with a tick at each censored patient.
$(call gallery,survival,survival)
# The cumulative incidence of relapse and of death without relapse in a
# synthetic cohort, beside one minus the Kaplan-Meier curve of relapse.
$(call gallery,competing,competing)
# The Kaplan-Meier curves of the 6-MP trial, with dashed Weibull fits of
# each arm carried past the follow-up to 52 weeks.
$(call gallery,parametric,parametric)
# The ROC curves of two synthetic markers, with the chance diagonal.
$(call gallery,roc,roc)
# The calibration plot and the decision curve of an overfitted risk model,
# and of the same model recalibrated, on 2000 synthetic patients.
$(call gallery,risk-model,risk_model)
# A Bland-Altman plot of two readers who measure 40 synthetic tumors.
$(call gallery,agreement,agreement)
# A forest plot of the 13 trials of the BCG vaccine against tuberculosis.
$(call gallery,forest,forest)
# A funnel plot of the BCG vaccine trials, with the fixed effect and its funnel.
$(call gallery,funnel,funnel)
# One SEIR epidemic with 0, 30 and 50 percent of the population vaccinated.
$(call gallery,epidemic,epidemic)
# 40 days of synthetic case counts with their fitted exponential growth.
$(call gallery,incidence,incidence)
# The years of life of a better diet at age 20, food by food, with intervals.
$(call gallery,longevity,longevity)
# The growth of three gut microbes on fiber, at each trade-off.
$(call gallery,gut-community,gut_community)
# What one cell of five kinds needs in a day, and the foods that bring it.
$(call gallery,cell-needs,cell_needs)
# The 40 molecules that one cell of five kinds holds.
$(call gallery,cell-molecules,cell_molecules)
# What too much of a food does, and how an artery hides its plaque.
$(call gallery,too-much,too_much)
# Where every gram of 10 g of spinach goes.
$(call gallery,food-fate,food_fate)
# Why ten markers are in the blood, and what a new diet does to them.
$(call gallery,blood-markers,blood_markers)
# What the records of a watch and a diet say to change first, for a person
# who does not exist.
$(call gallery,health-report,health_report)
# How much of the longest-life diet the needs of the cells explain.
$(call gallery,why-long-life,why_long_life)
# A bone segment from CT: RLE DICOM slices, two labels with smoothed
# surfaces, and the two-material voxel mesh under a platen, colored by
# von Mises stress.
$(call gallery,ct-to-fem,ct_to_fem)
# A steel tuning fork of ten-node tetrahedra: its first three natural
# modes, colored by motion.
$(call gallery,fem-modes,fem_modes)
# Half of a block of perfused tissue, cut through a needle held at 70 C,
# colored by temperature by Pennes' bioheat equation.
$(call gallery,bioheat,bioheat)
# The bioheat block heated by a needle for six minutes: its final
# temperatures, and its thermal dose with the ablated zone in red.
$(call gallery,ablation,ablation)
# A synthetic vessel that winds through soft tissue: its projection with
# the centered path, one axial slice, and the vessel straightened.
$(call gallery,vessel,vessel)
# The flow in a lid-driven cavity at a Reynolds number of 400: the speed,
# and streamlines of the main vortex and the two corner vortices.
$(call gallery,cavity-flow,cavity_flow)
# Air between a hot wall and a cold wall at a Rayleigh number of 100000:
# the temperature, and the streamlines of the natural convection.
$(call gallery,buoyant-cavity,buoyant_cavity)
