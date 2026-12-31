#include "runtime.hpp"
#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/godot.hpp>

using namespace godot;
using gas::EFAbilityRuntime;

void EFAbilityRuntime::_bind_methods() {
    ClassDB::bind_method(D_METHOD("prepare", "definitions"), &EFAbilityRuntime::prepare);
    ClassDB::bind_method(D_METHOD("plan_activation", "id", "context", "phase"),
                         &EFAbilityRuntime::plan_activation);
    ClassDB::bind_method(D_METHOD("cue_packets", "id", "trigger", "ref", "context"),
                         &EFAbilityRuntime::cue_packets);
    ClassDB::bind_method(D_METHOD("effect_spec", "id", "index", "context"), &EFAbilityRuntime::effect_spec);
    ClassDB::bind_method(D_METHOD("plan_tuned", "id", "context", "phase", "values", "amounts"),
                         &EFAbilityRuntime::plan_tuned);
    ClassDB::bind_method(D_METHOD("effect_tuned", "id", "index", "context", "values", "fields"),
                         &EFAbilityRuntime::effect_tuned);
    ClassDB::bind_method(D_METHOD("cues_tuned", "id", "trigger", "ref", "context", "values", "cues"),
                         &EFAbilityRuntime::cues_tuned);
    ClassDB::bind_method(D_METHOD("evaluate", "id", "expression", "overrides"), &EFAbilityRuntime::evaluate);
    ClassDB::bind_method(D_METHOD("listeners_for", "event"), &EFAbilityRuntime::listeners_for);
    ClassDB::bind_method(D_METHOD("chains_for", "id", "event"), &EFAbilityRuntime::chains_for);
    ClassDB::bind_method(D_METHOD("ids_with_tag", "path", "mode", "include_children"),
                         &EFAbilityRuntime::ids_with_tag);
}
static void initialize(ModuleInitializationLevel level) {
    if (level == MODULE_INITIALIZATION_LEVEL_SCENE)
        GDREGISTER_CLASS(EFAbilityRuntime);
}
static void terminate_module(ModuleInitializationLevel) {
}
extern "C" GDExtensionBool GDE_EXPORT ef_ability_init(GDExtensionInterfaceGetProcAddress proc,
                                                                   GDExtensionClassLibraryPtr lib,
                                                                   GDExtensionInitialization *initialization) {
    GDExtensionBinding::InitObject init(proc, lib, initialization);
    init.register_initializer(initialize);
    init.register_terminator(terminate_module);
    init.set_minimum_library_initialization_level(MODULE_INITIALIZATION_LEVEL_SCENE);
    return init.init();
}
