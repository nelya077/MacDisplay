// Run this in the same file as BrightnessKeys to exercise private handling without posting any events.
extension BrightnessKeys {
    func simulate(_ code:Int32,_ state:Int32,_ repeatFlag:Int = 0) -> Bool {
        let data = (Int(code)<<16) | (Int(state)<<8) | repeatFlag
        let simulated = NSEvent.otherEvent(with:.systemDefined,location:.zero,modifierFlags:[],timestamp:0,windowNumber:0,context:nil,subtype:Int16(NX_SUBTYPE_AUX_CONTROL_BUTTONS),data1:data,data2:-1)!
        let event = simulated.cgEvent!
        return handle(event.type,event)
    }
}
var steps:[Int] = []
var external = true
let keys = BrightnessKeys { step in
    if external { steps.append(step) }
    return external
}
precondition(keys.simulate(NX_KEYTYPE_BRIGHTNESS_DOWN,NX_KEYDOWN))
precondition(keys.simulate(NX_KEYTYPE_BRIGHTNESS_DOWN,NX_KEYDOWN,1))
precondition(keys.simulate(NX_KEYTYPE_BRIGHTNESS_DOWN,NX_KEYUP))
precondition(keys.simulate(NX_KEYTYPE_BRIGHTNESS_UP,NX_KEYDOWN))
precondition(keys.simulate(NX_KEYTYPE_BRIGHTNESS_UP,NX_KEYUP))
precondition(!keys.simulate(NX_KEYTYPE_SOUND_UP,NX_KEYDOWN))
external = false
precondition(!keys.simulate(NX_KEYTYPE_BRIGHTNESS_DOWN,NX_KEYDOWN))
precondition(!keys.simulate(NX_KEYTYPE_BRIGHTNESS_DOWN,NX_KEYUP))
precondition(!keys.simulate(NX_KEYTYPE_BRIGHTNESS_UP,NX_KEYDOWN))
precondition(!keys.simulate(NX_KEYTYPE_BRIGHTNESS_UP,NX_KEYUP))
precondition(steps == [-1,-1,1])
print("Passed brightness down, up, repeat, release, unrelated key, and macOS pass-through")
