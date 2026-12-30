// made by doomwall.py: the wall program for the drawing unit's step engine
#define HWSTEP_LEN 250
#define HWP_SOLID 0
#define HWP_TWO 55
#define HWP_TOP 136
#define HWP_PLAIN 203
#define HWP_COPY 242
#define HWR_ZERO 32
#define HWR_ONE 33
#define HWR_M1 34
#define HWR_X 35
#define HWR_X2 36
#define HWR_TOPFRAC 37
#define HWR_BOTFRAC 38
#define HWR_SCALE 39
#define HWR_CANG 40
#define HWR_TAN 41
#define HWR_DIST 42
#define HWR_OFF 43
#define HWR_SRC1 44
#define HWR_SRC2 45
#define HWR_PIXHIGH 46
#define HWR_PIXLOW 47
#define HWR_CC1 48
#define HWR_FC1 49
#define HWR_YL 50
#define HWR_YH 51
#define HWR_A 52
#define HWR_B 53
#define HWR_C 54
#define HWR_D 55
#define HWR_E 56
#define HWR_F 57
#define HWR_G 58
#define HWR_TC 59
#define HWR_H 60
#define HWR_I 61
#define HWR_Y1 62
#define HWR_CN 63
#define HWK_TOPSTEP 64
#define HWK_BOTSTEP 65
#define HWK_SCALESTEP 66
#define HWK_CC 67
#define HWK_FC 68
#define HWK_CTOP 69
#define HWK_CBOT 70
#define HWK_FTOP 71
#define HWK_FBOT 72
#define HWK_XTOV 73
#define HWK_SH15 74
#define HWK_MASK1 75
#define HWK_HGT1 76
#define HWK_MID1 77
#define HWK_MASK2 78
#define HWK_HGT2 79
#define HWK_MID2 80
#define HWK_LIGHTS 81
#define HWK_VH 82
#define HWK_STOP 83
#define HWK_HIGHSTEP 84
#define HWK_LOWSTEP 85
#define HWK_CKEEP 86
#define HWK_FKEEP 87
#define HWK_MSK 88
#define HWK_SRC 89
#define HWK_DST 90
static const unsigned int hwstep_prog[HWSTEP_LEN] = {
    0x78010700u,
    0x58122300u,
    0x09A20400u,
    0x41C3E000u,
    0x0900C000u,
    0x58522400u,
    0x19CE602Fu,
    0x4122EFFFu,
    0x09114000u,
    0x58AD2900u,
    0x09CE1C00u,
    0x21291000u,
    0x09A44000u,
    0x591E3100u,
    0x700D2A00u,
    0x41336000u,
    0x31C04000u,
    0x58E4C300u,
    0x09F97FFFu,
    0x19399100u,
    0x68054000u,
    0x195F9100u,
    0x0961A500u,
    0x49B5C200u,
    0x09E9E001u,
    0x0971A600u,
    0x500A9000u,
    0x29DDAB00u,
    0x640B1000u,
    0x214F1000u,
    0x644B9500u,
    0x0981A700u,
    0x680EAC00u,
    0x50089400u,
    0x39D91300u,
    0x0991A800u,
    0x648C1400u,
    0x31D19D00u,
    0x0831E001u,
    0x09422300u,
    0x5011B300u,
    0x64CC9100u,
    0x81EE4400u,
    0x09522400u,
    0x80164100u,
    0x50099200u,
    0x611A3200u,
    0x1052A000u,
    0x10632100u,
    0x0873A200u,
    0x84001D00u,
    0x8A006000u,
    0x615A8200u,
    0x08426002u,
    0x90000000u,
    0x78010700u,
    0x58122300u,
    0x09A20400u,
    0x41C3E000u,
    0x0900C000u,
    0x58522400u,
    0x19CE602Fu,
    0x4122EFFFu,
    0x09114000u,
    0x58AD2900u,
    0x09CE1C00u,
    0x21291000u,
    0x09A44000u,
    0x591E3100u,
    0x41336000u,
    0x700D2A00u,
    0x09F97FFFu,
    0x19399100u,
    0x31C04000u,
    0x195F9100u,
    0x58E4C300u,
    0x0961A500u,
    0x09E9E001u,
    0x0971A600u,
    0x500A9000u,
    0x640B1000u,
    0x214F1000u,
    0x68054000u,
    0x644B9500u,
    0x0981A700u,
    0x50089400u,
    0x648C1400u,
    0x49B5C200u,
    0x41476000u,
    0x29DDAB00u,
    0x0991A800u,
    0x195FB600u,
    0x09787FFFu,
    0x194A1100u,
    0x680EAC00u,
    0x64CC9100u,
    0x21FA9700u,
    0x39D91400u,
    0x81EE4400u,
    0x500A1200u,
    0x80164100u,
    0x31D19D00u,
    0x0DFA6000u,
    0x84302D00u,
    0x84001D00u,
    0x4157EFFFu,
    0x096FE001u,
    0x29DDAE00u,
    0x218F3700u,
    0x0998E001u,
    0x215A9600u,
    0x680EAF00u,
    0x198C1900u,
    0x39DA9300u,
    0x50099500u,
    0x09A23800u,
    0x31D19D00u,
    0x0831E001u,
    0x0D8AE000u,
    0x5011B300u,
    0x09422300u,
    0x8016C100u,
    0x619D1B00u,
    0x09522400u,
    0x84303000u,
    0x611A1F00u,
    0x1052A000u,
    0x10632100u,
    0x0873A200u,
    0x10E73400u,
    0x10F7B500u,
    0x84001D00u,
    0x8A006037u,
    0x615A9800u,
    0x08426002u,
    0x90000000u,
    0x78010700u,
    0x58122300u,
    0x09A20400u,
    0x41C3E000u,
    0x0900C000u,
    0x58522400u,
    0x19CE602Fu,
    0x4122EFFFu,
    0x09114000u,
    0x58AD2900u,
    0x09CE1C00u,
    0x21291000u,
    0x09A44000u,
    0x591E3100u,
    0x41336000u,
    0x700D2A00u,
    0x09F97FFFu,
    0x19399100u,
    0x31C04000u,
    0x195F9100u,
    0x58E4C300u,
    0x0961A500u,
    0x09E9E001u,
    0x0971A600u,
    0x500A9000u,
    0x640B1000u,
    0x214F1000u,
    0x68054000u,
    0x644B9500u,
    0x0981A700u,
    0x50089400u,
    0x648C1400u,
    0x49B5C200u,
    0x41476000u,
    0x0991A800u,
    0x195FB600u,
    0x09787FFFu,
    0x29DDAB00u,
    0x194A1100u,
    0x64CC9100u,
    0x21FA9700u,
    0x680EAC00u,
    0x39D91400u,
    0x500A1200u,
    0x0DFA6000u,
    0x218F3700u,
    0x0998E001u,
    0x09A23800u,
    0x31D19D00u,
    0x0831E001u,
    0x09422300u,
    0x5011B300u,
    0x81EE4400u,
    0x198C1900u,
    0x619D1B00u,
    0x09522400u,
    0x80164100u,
    0x611A1F00u,
    0x1052A000u,
    0x10632100u,
    0x0873A200u,
    0x10E73400u,
    0x84001D00u,
    0x8A006088u,
    0x615A9800u,
    0x08426002u,
    0x90000000u,
    0x58122300u,
    0x4122EFFFu,
    0x41336000u,
    0x0900C000u,
    0x58522400u,
    0x21291000u,
    0x0961A500u,
    0x09114000u,
    0x09F97FFFu,
    0x19399100u,
    0x195F9100u,
    0x09E9E001u,
    0x0971A600u,
    0x500A9000u,
    0x640B1000u,
    0x214F1000u,
    0x644B9500u,
    0x0981A700u,
    0x0991A800u,
    0x0831E001u,
    0x50089400u,
    0x5011B300u,
    0x648C1400u,
    0x64CC9100u,
    0x195FB600u,
    0x09787FFFu,
    0x218F3700u,
    0x0998E001u,
    0x21FA9700u,
    0x09422300u,
    0x198C1900u,
    0x09522400u,
    0x611A1F00u,
    0x1052A000u,
    0x10632100u,
    0x8A0060CBu,
    0x08426002u,
    0x615A9800u,
    0x90000000u,
    0x0831E001u,
    0x59523900u,
    0x5011B300u,
    0x09423A00u,
    0x8A0060F2u,
    0x08426002u,
    0x61DA4000u,
    0x90000000u,
};
