class_name BattleRoleConfig
extends Resource

enum Team { ALLY, ENEMY }
enum Role { ATTACKER, DEFENDER }

@export var initiator: Team = Team.ALLY
@export var arena_half_size: float = 36.0
@export var objective_pos: Vector3 = Vector3.ZERO
@export var defend_radius: float = 14.0
@export var attacker_spawn_z: float = 24.0
@export var defender_spawn_z: float = -18.0


func get_role(team: Team) -> Role:
	return Role.ATTACKER if team == initiator else Role.DEFENDER


func is_attacker(team: Team) -> bool:
	return get_role(team) == Role.ATTACKER


func is_defender(team: Team) -> bool:
	return get_role(team) == Role.DEFENDER


func get_spawn_z(team: Team) -> float:
	return attacker_spawn_z if is_attacker(team) else defender_spawn_z


func get_stance_name(team: Team) -> String:
	return "attacker" if is_attacker(team) else "defender"
