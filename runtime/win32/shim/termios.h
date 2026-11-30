/* shim/termios.h —— 控制台属性映射（tcgetattr/tcsetattr 真实现） */
#ifndef PX_WIN_SHIM_TERMIOS_H
#define PX_WIN_SHIM_TERMIOS_H
#include "pxcompat.h"
typedef unsigned int speed_t;
#ifndef B0
#define B0 0
#define B9600   9600
#define B19200  19200
#define B38400  38400
#define B57600  57600
#define B115200 115200
#define B230400 230400
#define B460800 460800
#define B921600 921600
#endif
#endif
