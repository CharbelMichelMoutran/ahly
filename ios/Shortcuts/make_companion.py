"""Builds the "Companion Tools" shortcut that the elder app runs for phone settings, alarms, timers and photos.

The app runs it through shortcuts:// with a JSON dictionary {command, value, label, phone}; see PhoneTools.swift.
Run: python3 make_companion.py, then sign and import with
  shortcuts sign --mode anyone --input tools.unsigned.shortcut --output "Companion Tools.shortcut"
  open -a Shortcuts "Companion Tools.shortcut"
Action names and parameters follow the open-source Cherri compiler (github.com/electrikmilk/cherri).
"""
import plistlib
import uuid

actions = []


def add(identifier, **parameters):
    action_uuid = str(uuid.uuid4()).upper()
    actions.append({"WFWorkflowActionIdentifier": identifier,
                    "WFWorkflowActionParameters": {"UUID": action_uuid, **parameters}})
    return action_uuid


def variable(name):
    return {"Value": {"Type": "Variable", "VariableName": name}, "WFSerializationType": "WFTextTokenAttachment"}


def output(action_uuid, name):
    return {"Value": {"Type": "ActionOutput", "OutputUUID": action_uuid, "OutputName": name},
            "WFSerializationType": "WFTextTokenAttachment"}


def text_with(name):
    return {"Value": {"string": "￼", "attachmentsByRange": {"{0, 1}": {"Type": "Variable", "VariableName": name}}},
            "WFSerializationType": "WFTextTokenString"}


def command_is(command):
    """The opening If. The variable must be marked as text, or iOS rejects the comparison."""
    typed = variable("command")
    typed["Value"]["Aggrandizements"] = [{"Type": "WFCoercionVariableAggrandizement", "CoercionItemClass": "WFStringContentItem"}]
    group = str(uuid.uuid4()).upper()
    actions.append({"WFWorkflowActionIdentifier": "is.workflow.actions.conditional", "WFWorkflowActionParameters": {
        "GroupingIdentifier": group, "WFControlFlowMode": 0, "WFCondition": 4,
        "WFConditionalActionString": command, "WFInput": {"Type": "Variable", "Variable": typed}}})
    return group


def end_if(group):
    add("is.workflow.actions.conditional", GroupingIdentifier=group, WFControlFlowMode=2)


def when(command, *body):
    """If command is <command>: run body. Each body item is (identifier, parameters)."""
    group = command_is(command)
    for identifier, parameters in body:
        add(identifier, **parameters)
    end_if(group)


# Read {command, value, phone} from the input.
dictionary = add("is.workflow.actions.detect.dictionary",
                 WFInput={"Value": {"Type": "ExtensionInput"}, "WFSerializationType": "WFTextTokenAttachment"})
for key in ["command", "value", "label", "phone"]:
    value = add("is.workflow.actions.getvalueforkey", WFDictionaryKey=key, WFInput=output(dictionary, "Dictionary"))
    add("is.workflow.actions.setvariable", WFVariableName=key, WFInput=output(value, "Dictionary Value"))

# Switches: one branch per state, so each branch has a single fixed action.
for state, on in [("on", True), ("off", False)]:
    when(f"wifi_{state}", ("is.workflow.actions.wifi.set", {"OnValue": on}))
    when(f"bluetooth_{state}", ("is.workflow.actions.bluetooth.set", {"OnValue": on}))
    when(f"low_power_mode_{state}", ("is.workflow.actions.lowpowermode.set", {"OnValue": on}))
    when(f"dark_mode_{state}", ("is.workflow.actions.appearance", {"operation": "set", "style": "dark" if on else "light"}))
    when(f"do_not_disturb_{state}", ("is.workflow.actions.dnd.set", {
        "Enabled": 1 if on else 0,
        "FocusModes": {"Identifier": "com.apple.donotdisturb.mode.default", "DisplayString": "Do Not Disturb"},
    }))
    when(f"rotation_lock_{state}", ("is.workflow.actions.orientationlock.set", {"OnValue": on}))

TEXT_SIZE = "com.apple.AccessibilityUtilities.AXSettingsShortcuts.AXSetLargeTextIntent"
when("bigger_text_on", (TEXT_SIZE, {"textSize": "Accessibility Large"}))
when("bigger_text_off", (TEXT_SIZE, {"textSize": "Default"}))
when("volume", ("is.workflow.actions.setvolume", {"WFVolume": text_with("value")}))
when("timer", ("is.workflow.actions.timer.start", {
    "WFDuration": {"Value": {"Magnitude": text_with("value"), "Unit": "min"}, "WFSerializationType": "WFQuantityFieldValue"},
}))
when("alarm", ("com.apple.mobiletimer-framework.MobileTimerIntents.MTCreateAlarmIntent", {
    "dateComponents": text_with("value"), "name": text_with("label"), "allowsSnooze": True, "OpenWhenRun": False,
    "AppIntentDescriptor": {"BundleIdentifier": "com.apple.clock", "AppIntentIdentifier": "CreateAlarmIntent"},
}))

# send_text: a text message with no Send button.
when("send_text", ("is.workflow.actions.sendmessage", {
    "WFSendMessageContent": text_with("value"), "WFSendMessageActionRecipients": text_with("phone"), "ShowWhenRun": False}))

# send_latest_photo: the newest photo, by text message, with no Send button.
group = command_is("send_latest_photo")
photo = add("is.workflow.actions.getlastphoto", WFGetLatestPhotoCount=1, WFGetLatestPhotosActionIncludeScreenshots=False)
add("is.workflow.actions.sendmessage", WFSendMessageContent={
    "Value": {"string": "￼", "attachmentsByRange": {"{0, 1}": {"Type": "ActionOutput", "OutputUUID": photo, "OutputName": "Latest Photos"}}},
    "WFSerializationType": "WFTextTokenString"},
    WFSendMessageActionRecipients=text_with("phone"), ShowWhenRun=False)
end_if(group)

shortcut = {
    "WFWorkflowActions": actions,
    "WFWorkflowClientVersion": "5114.0.6.204",
    "WFWorkflowMinimumClientVersion": 900,
    "WFWorkflowIcon": {"WFWorkflowIconStartColor": 4282601983, "WFWorkflowIconGlyphNumber": 59511},
    "WFWorkflowInputContentItemClasses": ["WFStringContentItem", "WFDictionaryContentItem"],
    "WFWorkflowHasShortcutInputVariables": True,
    "WFWorkflowTypes": [],
    "WFWorkflowImportQuestions": [],
}
with open("tools.unsigned.shortcut", "wb") as file:
    plistlib.dump(shortcut, file, fmt=plistlib.FMT_BINARY)
print(len(actions), "actions")
