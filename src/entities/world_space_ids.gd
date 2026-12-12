class_name WorldSpaceIds
extends RefCounted

## Stable, save-safe identities for spaces currently supported by the demo.
const EXTERIOR := "world:exterior"
const DEMO_COURTYARD := "interior:demo:courtyard"
const DEMO_BACKROOM := "interior:demo:backroom"
const DEMO_KIOSK := "interior:demo:kiosk"


static func is_supported(space_id: Variant) -> bool:
	return (
		typeof(space_id) == TYPE_STRING
		and space_id in [EXTERIOR, DEMO_COURTYARD, DEMO_BACKROOM, DEMO_KIOSK]
	)
