Config = {
    Debug = false,
    InteractionDistance = 2.25,
    ServerValidationDistance = 4.0,
    OpenControl = 'B',
    PickupControl = 'G',
    Placement = {
        confirmControl = 0x07CE1E61,
        cancelControl = 0x156F7119,
        initialDistance = 1.5,
        maxDistance = 3.0,
        mouseSensitivity = 0.05,
        alpha = 140,
        reservationSeconds = 120
    },
    OpenApproachDistance = 1.05,
    OpenApproachTimeoutMs = 4000,
    PromptGroupLabel = 'Storage',
    OpenAnimation = {
        dictionary = 'mech_ransack@chest@med@open@crouch@b', clip = 'base', durationMs = 1200
    },
    CrouchAnimation = {
        dictionary = 'amb_work@world_human_crouch_inspect@male_a@idle_a', clip = 'idle_a'
    },
    StandAnimation = {
        dictionary = 'amb_work@world_human_crouch_inspect@male_a@stand_exit',
        clip = 'exit_front',
        durationMs = 1200
    },
    Chests = {
        storage_chest = {
            itemName = 'storage_chest',
            label = 'Storage Chest',
            model = 'p_chest01x',
            groundOffset = -0.08,
            shared = false,
            maxSlots = 50,
            maxWeight = 250.0,
            restrictedItems = {},
            pickupEmptyOnly = true,
            authorizationAction = nil
        }
    }
}
