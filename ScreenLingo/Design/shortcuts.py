"""Writes the ready-made shortcuts of the app, unsigned: python3 Design/shortcuts.py <folder>

Shortcuts only imports files signed by Apple, which takes a Mac with an iCloud account
(`shortcuts sign --mode anyone`) or a signing service. The signed copies are in App/Resources/Shortcuts;
`python3 Design/shortcuts.py --check` makes sure that they hold what is described here, and nothing
else (it needs `pip install lzfse`).
"""
import plistlib
import sys
import uuid
from pathlib import Path

APP = {"BundleIdentifier": "app.screenlingo.ios", "Name": "ScreenLingo", "TeamIdentifier": "0000000000"}
SIGNED = Path(__file__).parent.parent / "App/Resources/Shortcuts"


def identifier(name):
    """The same for the same name, so that writing the files again changes nothing."""
    return str(uuid.uuid5(uuid.NAMESPACE_URL, "app.screenlingo.ios/" + name)).upper()


def apple(action, **parameters):
    return {"WFWorkflowActionIdentifier": f"is.workflow.actions.{action}",
            "WFWorkflowActionParameters": {"UUID": identifier(action), **parameters}}


def ours(intent, **parameters):
    return {"WFWorkflowActionIdentifier": f"{APP['BundleIdentifier']}.{intent}",
            "WFWorkflowActionParameters": {"UUID": identifier(intent),
                                           "AppIntentDescriptor": {**APP, "AppIntentIdentifier": intent}, **parameters}}


def output(action, name):
    return {"Value": {"Type": "ActionOutput", "OutputUUID": identifier(action), "OutputName": name},
            "WFSerializationType": "WFTextTokenAttachment"}


def of_notification(part):
    variable = {"Type": "TriggerOutput", "TriggerIdentifier": "WFNotificationTrigger",
                "Aggrandizements": [{"Type": "WFPropertyVariableAggrandizement", "PropertyName": part}]}
    return {"Value": {"string": "\ufffc", "attachmentsByRange": {"{0, 1}": variable}},
            "WFSerializationType": "WFTextTokenString"}


def trigger(kind, **parameters):
    return {"WFTriggerIdentifier": kind, "WFTriggerUUID": identifier(kind), "WFTriggerSerializedParameters": parameters}


def shortcut(*actions, trigger=None, glyph):
    return {
        "WFWorkflowActions": list(actions),
        "WFWorkflowTriggers": [trigger] if trigger else [],
        "WFWorkflowIcon": {"WFWorkflowIconStartColor": 4274264319, "WFWorkflowIconGlyphNumber": glyph},
        "WFWorkflowMinimumClientVersion": 900,
        "WFWorkflowMinimumClientVersionString": "900",
        "WFWorkflowClientVersion": "5037.109",
        "WFWorkflowTypes": ["WFWorkflowTypeShowInSearch"],
        "WFWorkflowImportQuestions": [],
        "WFWorkflowInputContentItemClasses": [],
        "WFWorkflowOutputContentItemClasses": [],
        "WFWorkflowHasShortcutInputVariables": False,
        "WFWorkflowHasOutputFallback": False,
        "WFQuickActionSurfaces": [],
    }


SHORTCUTS = {
    # Assigned to the Action button, Back Tap or a control: the screen, translated where the texts stand.
    "Screen": shortcut(
        apple("takescreenshot"), ours("TranslateScreenshotIntent", image=output("takescreenshot", "Screenshot")),
        glyph=59511),
    # The same, with the translations in a panel over the app that is open.
    "Panel": shortcut(
        apple("takescreenshot"), ours("TranslateImageIntent", image=output("takescreenshot", "Screenshot")),
        glyph=59511),
    "Screenshots": shortcut(
        apple("getlastscreenshot", WFGetLatestPhotoCount=1),
        ours("TranslateImageIntent", image=output("getlastscreenshot", "Latest Screenshots")),
        trigger=trigger("WFScreenshotTrigger"), glyph=59511),
    # One app is chosen already, as an example: the others are added in Shortcuts.
    "Notifications": shortcut(
        ours("TranslateNotificationIntent", message=of_notification("Body"), heading=of_notification("Title")),
        trigger=trigger("WFNotificationTrigger", SelectedApps={
            "BundleIdentifier": "net.whatsapp.WhatsApp", "Name": "WhatsApp", "TeamIdentifier": "None"}),
        glyph=59511),
}

def signed(name):
    """What is inside a signed file: an archive, compressed but not encrypted, after the signature."""
    import lzfse
    data = (SIGNED / f"{name}.shortcut").read_bytes()
    archive = lzfse.decompress(data[data.index(b"bvx"):data.rindex(b"bvx$") + 4])
    return plistlib.loads(archive[archive.index(b"bplist00"):])


def check():
    for name, content in SHORTCUTS.items():
        found = signed(name)
        for key in ["WFWorkflowActions", "WFWorkflowTriggers"]:
            if found.get(key, []) != content[key]:
                sys.exit(f"{name}: {key} differ from the description. Write the files again and have them signed.")
    print(f"{len(SHORTCUTS)} shortcuts hold what they should.")


def write(folder):
    folder.mkdir(parents=True, exist_ok=True)
    for name, content in SHORTCUTS.items():
        (folder / f"{name}.shortcut").write_bytes(plistlib.dumps(content, fmt=plistlib.FMT_BINARY))


if __name__ == "__main__":
    if len(sys.argv) != 2:
        sys.exit(__doc__)
    check() if sys.argv[1] == "--check" else write(Path(sys.argv[1]))
