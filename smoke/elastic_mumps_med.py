#!/usr/bin/env python3
"""Caso elástico 3D de referencia para validar Code_Aster + MUMPS + MED.

Barra prismática 1x1x1 m (E = 210e9 Pa, nu = 0.0 -> tracción uniaxial pura):
- X = 0: DX = 0, más restricciones mínimas de cuerpo rígido (DY=0 en Y=0, DZ=0 en Z=0)
- X = 1: presión negativa (tracción) PRES = -1.0e6 Pa sobre la cara X = 1 (área A = 1 m²)
Solución analítica exacta:
- Desplazamiento en X = 1: ux = (sigma * L) / E = 1e6 / 210e9 = 4.7619047619e-6 m
- Fuerza resultante de reacción en X = 0: Rx = -1.0e6 N (equilibrio con +1.0e6 N)
Además exporta el resultado a MED y vuelve a leerlo desde MED.
"""
import math
import os
import sys

import code_aster
from code_aster.Commands import (
    AFFE_CHAR_MECA,
    AFFE_MATERIAU,
    AFFE_MODELE,
    CALC_CHAMP,
    DEBUT,
    DEFI_GROUP,
    DEFI_MATERIAU,
    FIN,
    IMPR_RESU,
    LIRE_MAILLAGE,
    LIRE_RESU,
    MECA_STATIQUE,
    POST_RELEVE_T,
)

mesh_path = os.environ.get("ASTER_SMOKE_MESH", "cube.med")
out_med = os.environ.get("ASTER_SMOKE_OUT_MED", "result.rmed")

DEBUT(LANG="EN")

E = 210.0e9
NU = 0.0
SIGMA = 1.0e6
L = 1.0
AREA = 1.0
EXPECTED_UX = SIGMA * L / E
EXPECTED_RX = -SIGMA * AREA

mesh = LIRE_MAILLAGE(UNITE=20, FORMAT="MED")
mesh = DEFI_GROUP(reuse=mesh, MAILLAGE=mesh, CREA_GROUP_NO=_F(TOUT_GROUP_MA="OUI"))

model = AFFE_MODELE(
    MAILLAGE=mesh,
    AFFE=_F(TOUT="OUI", PHENOMENE="MECANIQUE", MODELISATION="3D"),
)

steel = DEFI_MATERIAU(ELAS=_F(E=E, NU=NU))
field_mat = AFFE_MATERIAU(MAILLAGE=mesh, AFFE=_F(TOUT="OUI", MATER=steel))

bc = AFFE_CHAR_MECA(
    MODELE=model,
    DDL_IMPO=(
        _F(GROUP_MA="FIX_X", DX=0.0),
        _F(GROUP_MA="FIX_Y", DY=0.0),
        _F(GROUP_MA="FIX_Z", DZ=0.0),
    ),
    PRES_REP=_F(GROUP_MA="LOAD_X", PRES=-SIGMA),
)

res = MECA_STATIQUE(
    MODELE=model,
    CHAM_MATER=field_mat,
    EXCIT=_F(CHARGE=bc),
    SOLVEUR=_F(METHODE="MUMPS", RENUM=os.environ.get("ASTER_SMOKE_RENUM", "METIS")),
)

res = CALC_CHAMP(
    reuse=res,
    RESULTAT=res,
    FORCE="REAC_NODA",
    CONTRAINTE="SIGM_NOEU",
)

tab_dx = POST_RELEVE_T(
    ACTION=_F(
        OPERATION="EXTRACTION",
        INTITULE="UX_END",
        RESULTAT=res,
        NOM_CHAM="DEPL",
        GROUP_NO="LOAD_X",
        NOM_CMP="DX",
    )
)
rows_dx = tab_dx.EXTR_TABLE().values()["DX"]
ux_mean = sum(rows_dx) / len(rows_dx)
ux_err = abs(ux_mean - EXPECTED_UX) / EXPECTED_UX

tab_rx = POST_RELEVE_T(
    ACTION=_F(
        OPERATION="EXTRACTION",
        INTITULE="RX_FIX",
        RESULTAT=res,
        NOM_CHAM="REAC_NODA",
        GROUP_NO="FIX_X",
        RESULTANTE="DX",
    )
)
rx_sum = tab_rx.EXTR_TABLE().values()["DX"][0]
rx_err = abs(rx_sum - EXPECTED_RX) / abs(EXPECTED_RX)

print(
    f"ASTER_VERIFY ux_mean={ux_mean:.12e} expected={EXPECTED_UX:.12e} rel_err={ux_err:.3e}"
)
print(
    f"ASTER_VERIFY rx_sum={rx_sum:.12e} expected={EXPECTED_RX:.12e} rel_err={rx_err:.3e}"
)

assert ux_err < 1.0e-5, f"Displacement mismatch: {ux_mean} vs {EXPECTED_UX}"
assert rx_err < 1.0e-5, f"Reaction equilibrium mismatch: {rx_sum} vs {EXPECTED_RX}"

IMPR_RESU(
    FORMAT="MED",
    UNITE=80,
    RESU=(
        _F(RESULTAT=res, NOM_CHAM="DEPL", NOM_CHAM_MED="DEPL_OUT"),
        _F(RESULTAT=res, NOM_CHAM="REAC_NODA", NOM_CHAM_MED="REAC_OUT"),
    ),
)

# Volver a leer el archivo MED recién escrito para comprobar lectura/escritura MED.
res_reread = LIRE_RESU(
    TYPE_RESU="EVOL_ELAS",
    FORMAT="MED",
    MODELE=model,
    UNITE=80,
    TOUT_ORDRE="OUI",
    FORMAT_MED=_F(NOM_CHAM="DEPL", NOM_CHAM_MED="DEPL_OUT"),
)
tab_dx2 = POST_RELEVE_T(
    ACTION=_F(
        OPERATION="EXTRACTION",
        INTITULE="UX_REREAD",
        RESULTAT=res_reread,
        NOM_CHAM="DEPL",
        GROUP_NO="LOAD_X",
        NOM_CMP="DX",
    )
)
rows_dx2 = tab_dx2.EXTR_TABLE().values()["DX"]
ux_reread = sum(rows_dx2) / len(rows_dx2)
assert abs(ux_reread - ux_mean) / abs(ux_mean) < 1.0e-12, "MED roundtrip mismatch"
print(f"ASTER_VERIFY med_roundtrip_ux={ux_reread:.12e} OK")

FIN()
