import plistlib, sys, os, uuid
out = sys.argv[1]; os.makedirs(out, exist_ok=True)
APP = {"BundleIdentifier": "app.screenlingo.ios", "Name": "ScreenLingo", "TeamIdentifier": "0000000000"}
def tok(prop):
    return {"Value": {"string": "\ufffc", "attachmentsByRange": {"{0, 1}": {"Type": "TriggerOutput", "TriggerIdentifier": "WFNotificationTrigger",
        "Aggrandizements": [{"Type": "WFPropertyVariableAggrandizement", "PropertyName": prop}]}}}, "WFSerializationType": "WFTextTokenString"}
def act(intent, **p):
    return {"WFWorkflowActionIdentifier": f"app.screenlingo.ios.{intent}", "WFWorkflowActionParameters": {"UUID": str(uuid.uuid4()).upper(),
        "AppIntentDescriptor": {**APP, "AppIntentIdentifier": intent}, **p}}
def flow(actions, triggers=(), color=4274264319, glyph=59511):
    return {"WFWorkflowActions": actions, "WFWorkflowTriggers": list(triggers), "WFWorkflowMinimumClientVersion": 900,
        "WFWorkflowMinimumClientVersionString": "900", "WFWorkflowClientVersion": "5037.109", "WFWorkflowHasShortcutInputVariables": False,
        "WFWorkflowIcon": {"WFWorkflowIconStartColor": color, "WFWorkflowIconGlyphNumber": glyph}, "WFWorkflowImportQuestions": [],
        "WFWorkflowTypes": ["WFWorkflowTypeShowInSearch"], "WFQuickActionSurfaces": [], "WFWorkflowInputContentItemClasses": [],
        "WFWorkflowOutputContentItemClasses": [], "WFWorkflowHasOutputFallback": False}
shot = str(uuid.uuid4()).upper()
screen = flow([{"WFWorkflowActionIdentifier": "is.workflow.actions.takescreenshot", "WFWorkflowActionParameters": {"UUID": shot}},
    act("TranslateImageIntent", image={"Value": {"OutputUUID": shot, "Type": "ActionOutput", "OutputName": "Screenshot"}, "WFSerializationType": "WFTextTokenAttachment"})])
def notification(apps):
    return flow([act("TranslateNotificationIntent", message=tok("Body"), heading=tok("Title"), app=tok("App"))],
        [{"WFTriggerIdentifier": "WFNotificationTrigger", "WFTriggerUUID": str(uuid.uuid4()).upper(), "WFTriggerSerializedParameters": apps}])
wa = {"BundleIdentifier": "net.whatsapp.WhatsApp", "Name": "WhatsApp", "TeamIdentifier": "None"}
ms = {"BundleIdentifier": "com.apple.MobileSMS", "Name": "Messages", "TeamIdentifier": "None"}
for name, f in {"screen": screen, "notify-one": notification({"SelectedApps": wa}), "notify-many": notification({"SelectedApps": [wa, ms]}), "notify-none": notification({})}.items():
    plistlib.dump(f, open(f"{out}/{name}.shortcut", "wb"), fmt=plistlib.FMT_BINARY)
