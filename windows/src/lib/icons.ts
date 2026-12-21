// Iconos Fluent de Windows 11 (MIT, @fluentui/svg-icons). Rellenos en la barra lateral, como en Mac.
import add from "@fluentui/svg-icons/icons/add_20_regular.svg?raw";
import arrowRight from "@fluentui/svg-icons/icons/arrow_right_20_filled.svg?raw";
import arrowSort from "@fluentui/svg-icons/icons/arrow_sort_20_regular.svg?raw";
import arrowUpRight from "@fluentui/svg-icons/icons/arrow_up_right_20_regular.svg?raw";
import arrowClockwise from "@fluentui/svg-icons/icons/arrow_clockwise_20_regular.svg?raw";
import arrowUndo from "@fluentui/svg-icons/icons/arrow_undo_20_regular.svg?raw";
import attach from "@fluentui/svg-icons/icons/attach_20_regular.svg?raw";
import checkmark from "@fluentui/svg-icons/icons/checkmark_20_regular.svg?raw";
import chevronDown from "@fluentui/svg-icons/icons/chevron_down_16_filled.svg?raw";
import chevronRight from "@fluentui/svg-icons/icons/chevron_right_16_filled.svg?raw";
import clockFilled from "@fluentui/svg-icons/icons/clock_20_filled.svg?raw";
import clock from "@fluentui/svg-icons/icons/clock_16_regular.svg?raw";
import clockAlarmFilled from "@fluentui/svg-icons/icons/clock_alarm_20_filled.svg?raw";
import contactCardFilled from "@fluentui/svg-icons/icons/contact_card_20_filled.svg?raw";
import contactCard from "@fluentui/svg-icons/icons/contact_card_20_regular.svg?raw";
import copy from "@fluentui/svg-icons/icons/copy_20_regular.svg?raw";
import deleteFilled from "@fluentui/svg-icons/icons/delete_20_filled.svg?raw";
import deleteRegular from "@fluentui/svg-icons/icons/delete_20_regular.svg?raw";
import dismiss from "@fluentui/svg-icons/icons/dismiss_20_regular.svg?raw";
import dismissCircle from "@fluentui/svg-icons/icons/dismiss_circle_16_filled.svg?raw";
import documentText from "@fluentui/svg-icons/icons/document_text_20_regular.svg?raw";
import documentTextFilled from "@fluentui/svg-icons/icons/document_text_20_filled.svg?raw";
import emoji from "@fluentui/svg-icons/icons/emoji_24_regular.svg?raw";
import eye from "@fluentui/svg-icons/icons/eye_20_regular.svg?raw";
import eyeOff from "@fluentui/svg-icons/icons/eye_off_20_regular.svg?raw";
import folderFilled from "@fluentui/svg-icons/icons/folder_20_filled.svg?raw";
import folderAdd from "@fluentui/svg-icons/icons/folder_add_20_regular.svg?raw";
import folderAddFilled from "@fluentui/svg-icons/icons/folder_add_20_filled.svg?raw";
import folderOpen from "@fluentui/svg-icons/icons/folder_open_20_regular.svg?raw";
import history from "@fluentui/svg-icons/icons/history_20_regular.svg?raw";
import keyFilled from "@fluentui/svg-icons/icons/key_20_filled.svg?raw";
import key from "@fluentui/svg-icons/icons/key_20_regular.svg?raw";
import lock from "@fluentui/svg-icons/icons/lock_closed_20_regular.svg?raw";
import lockShield from "@fluentui/svg-icons/icons/lock_shield_20_regular.svg?raw";
import more from "@fluentui/svg-icons/icons/more_horizontal_20_regular.svg?raw";
import noteFilled from "@fluentui/svg-icons/icons/note_20_filled.svg?raw";
import note from "@fluentui/svg-icons/icons/note_20_regular.svg?raw";
import paymentFilled from "@fluentui/svg-icons/icons/payment_20_filled.svg?raw";
import payment from "@fluentui/svg-icons/icons/payment_20_regular.svg?raw";
import passkey from "@fluentui/svg-icons/icons/person_passkey_20_filled.svg?raw";
import search from "@fluentui/svg-icons/icons/search_20_regular.svg?raw";
import settings from "@fluentui/svg-icons/icons/settings_20_regular.svg?raw";
import shieldCheck from "@fluentui/svg-icons/icons/shield_checkmark_20_filled.svg?raw";
import shieldError from "@fluentui/svg-icons/icons/shield_error_20_filled.svg?raw";
import shieldErrorRegular from "@fluentui/svg-icons/icons/shield_error_20_regular.svg?raw";
import stackFilled from "@fluentui/svg-icons/icons/stack_20_filled.svg?raw";
import starFilled from "@fluentui/svg-icons/icons/star_20_filled.svg?raw";
import star from "@fluentui/svg-icons/icons/star_20_regular.svg?raw";
import tagFilled from "@fluentui/svg-icons/icons/tag_20_filled.svg?raw";
import warning from "@fluentui/svg-icons/icons/warning_20_regular.svg?raw";
import password from "@fluentui/svg-icons/icons/password_20_regular.svg?raw";
import heartPulse from "@fluentui/svg-icons/icons/heart_pulse_20_filled.svg?raw";
import edit from "@fluentui/svg-icons/icons/edit_20_regular.svg?raw";
import globe from "@fluentui/svg-icons/icons/globe_20_regular.svg?raw";
import save from "@fluentui/svg-icons/icons/arrow_download_20_regular.svg?raw";
import subtract from "@fluentui/svg-icons/icons/subtract_circle_20_regular.svg?raw";
import info from "@fluentui/svg-icons/icons/info_20_regular.svg?raw";
import eyeOffFilled from "@fluentui/svg-icons/icons/eye_off_16_regular.svg?raw";
import fingerprint from "@fluentui/svg-icons/icons/fingerprint_24_regular.svg?raw";

const raw = {
  add, arrowRight, arrowSort, arrowUpRight, arrowClockwise, arrowUndo, attach, checkmark, chevronDown, chevronRight,
  clockFilled, clock, clockAlarmFilled, contactCardFilled, contactCard, copy, deleteFilled, deleteRegular, dismiss,
  dismissCircle, documentText, documentTextFilled, emoji, eye, eyeOff, folderFilled, folderAdd, folderAddFilled,
  folderOpen, history, keyFilled, key, lock, lockShield, more, noteFilled, note, paymentFilled, payment, passkey,
  search, settings, shieldCheck, shieldError, shieldErrorRegular, stackFilled, starFilled, star, tagFilled, warning,
  password, heartPulse, edit, globe, save, subtract, info, eyeOffFilled, fingerprint,
};

export type IconName = keyof typeof raw;

// Los SVG de Fluent vienen sin color: se pintan con el color del texto.
export const icons: Record<IconName, string> = Object.fromEntries(
  Object.entries(raw).map(([name, svg]) => [
    name,
    svg.replace("<svg ", '<svg fill="currentColor" aria-hidden="true" focusable="false" ').replace(/ width="\d+" height="\d+"/, ""),
  ]),
) as Record<IconName, string>;
