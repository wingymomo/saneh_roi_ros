# SanehRoiRos

To start your Phoenix server:

* Run `mix setup` to install and setup dependencies
* Start Phoenix endpoint with `mix phx.server` or inside IEx with `iex -S mix phx.server`

Now you can visit [`localhost:4000`](http://localhost:4000) from your browser.

Ready to run in production? Please [check our deployment guides](https://phoenix.hexdocs.pm/deployment.html).

## Printing to the kitchen

Sending a round to the kitchen prints its ใบครัว on a 58 mm ESC/POS thermal
printer, through [escpos](https://github.com/wingymomo/escpos) and
[usbex](https://github.com/wingymomo/usbex). The layout follows the kitchen
ticket mockups and `docs/design-handoff/PRINT.md`. The ticket is drawn as
pixels rather than typed out of the printer's character ROM: the printer's
own Thai font gives every vowel and tone mark a cell of its own instead of
stacking it over its consonant. Pango does the shaping instead, which is what
needs installing:

    pacman -S pango libthai noto-fonts libusb

The app works without a printer: with none set up, sending to the kitchen
shows the queue number and prints nothing. Which printer to open comes from
the environment; on a development machine, put it in `mise.local.toml`
(ignored by git):

    [env]
    PRINTER_VENDOR_ID = "0483"
    PRINTER_PRODUCT_ID = "070b"


| | |
|---|---|
| `PRINTER_VENDOR_ID`, `PRINTER_PRODUCT_ID` | a USB printer, by the hex ids `lsusb` shows, e.g. `0483` / `070b` |
| `PRINTER_DEVICE` | a character device instead, e.g. `/dev/usb/lp0` |
| `PRINTER_HOST`, `PRINTER_PORT` | a network printer (port `9100` by default) |
| `PRINTER=off` | no printer, even when the others are set |
| `PRINTER_FONT` | the font family, `Noto Sans Thai` by default |
| `PRINTER_CUT` | `partial` (default: cut, leaving a tab holding the ticket on), `full`, or `none` for a printer without a cutter |

`0483:070b` is an Xprinter that reports itself as an EPSON TM-T88III.

A USB printer is owned by `root` until a `udev` rule says otherwise, and
connecting fails with `:access`. Give it to the `lp` group (and be in it):

    # /etc/udev/rules.d/70-saneh-roi-ros.rules
    SUBSYSTEM=="usb", ATTR{idVendor}=="0483", ATTR{idProduct}=="070b", MODE="0660", GROUP="lp", TAG+="uaccess"

    sudo udevadm control --reload && sudo udevadm trigger --subsystem-match=usb

To find out whether that all worked without sending an order, stop the server
and print a test page:

    mix printer.test

A printer that is switched off, out of paper or unplugged is picked up again
as soon as it comes back. The round is saved with its queue number either
way, and the table plan says the ticket did not come out, with พิมพ์ใหม่ to
try again. Printing never crashes the app: a printer process that keeps
failing is given up on, and the app carries on as if there were no printer.

## Learn more

* Official website: https://www.phoenixframework.org/
* Guides: https://phoenix.hexdocs.pm/overview.html
* Docs: https://phoenix.hexdocs.pm
* Forum: https://elixirforum.com/c/phoenix-forum
* Source: https://github.com/phoenixframework/phoenix
