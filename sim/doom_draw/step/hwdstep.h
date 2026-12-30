// made by dukewall.py: the wall program for the drawing unit's step engine
#define HWDSTEP_LEN 53
#define HWDP_WALL 0
#define HWDR_ZERO 32
#define HWDR_X 33
#define HWDR_X2 34
#define HWDR_M1 35
#define HWDR_XPAN 36
#define HWDR_SHADE 37
#define HWDR_SRC 38
#define HWDR_ZD 39
#define HWDR_ROW0 40
#define HWDR_A 41
#define HWDR_B 42
#define HWDR_C 43
#define HWDR_D 44
#define HWDR_E 45
#define HWDR_F 46
#define HWDR_G 47
#define HWDR_H 48
#define HWDR_SH 49
#define HWDR_ONE 50
#define HWDK_UM 64
#define HWDK_DM 65
#define HWDK_UWAL 66
#define HWDK_DWAL 67
#define HWDK_SWAL 68
#define HWDK_LWAL 69
#define HWDK_WY 70
#define HWDK_STOP 71
#define HWDK_VIS 72
#define HWDK_MAXSHADE 73
#define HWDK_TSIZX 74
#define HWDK_TSIZY 75
#define HWDK_YSCALE 76
#define HWDK_HORIZ 77
#define HWDK_C320 78
#define HWDK_C512 79
#define HWDK_GO 80
static const unsigned int hwdstep_prog[HWDSTEP_LEN] = {
    0x58112000,
    0x10902600,
    0x10A02600,
    0x0894C000,
    0x58512100,
    0x08B10200,
    0x08A54000,
    0x58912200,
    0x2094C000,
    0x58D12300,
    0x1104AD00,
    0x08216002,
    0x18A54000,
    0x5925A400,
    0x50048A00,
    0x08C04000,
    0x5965A500,
    0x08D24000,
    0x00000000,
    0x7806AA00,
    0x08E04400,
    0x00000000,
    0x68072A00,
    0x10D6C100,
    0x00000000,
    0x6806AB00,
    0x80134100,
    0x68062800,
    0x0912C300,
    0x68062C00,
    0x21188000,
    0x08F04100,
    0x1918A900,
    0x68080F00,
    0x80600F00,
    0x10F50900,
    0x8053C100,
    0x6804AE00,
    0x08F7FFFF,
    0x09044100,
    0x6808AF00,
    0x08F7B000,
    0x09080100,
    0x08F7C100,
    0x0810E001,
    0x31080F00,
    0x00000000,
    0x87301000,
    0x5000A700,
    0x8E006000,
    0x00000000,
    0x00000000,
    0x90000000,
};
