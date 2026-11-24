本包包含已整理备份中的原脚本，未改算法。使用已部署项目的 src 和私有资源。
test_scaffold.py 调用原 smoke_pose_admission_gate.py，测试一个真实骨架与受体的
DSSP、坐标放置、姿态采样、骨架碰撞和准入检查。保留原默认参数。
它不是全库筛选，不输出可直接训练的新起点。原测试要求同时出现准入和硬碰撞拒绝，
因此失败要阅读 reason，不能一概视为安装错误。无需重新训练或预测。

原生产链：audit_scaffold_library -> build_hhh_scaffold_index ->
query_target_conditioned_hhh -> build_multi_scaffold_pose_workplan ->
execute_multi_scaffold_pose_shard -> select_global_refine_poses ->
cache_selected_pose_opportunity_maps -> cache_generalized_scaffold_pose_contexts。
之后还有设计掩码、rotamer 验证与训练起点构建，尚未在新机器从头验证。
全库索引会验证 Cao 发布元数据及集合完整性；21 个训练骨架不是完整发布库。

无 MCTS 生成：本轮查阅的源码尚未确认现成入口。
run_generation4_evaluation_search.py 的 POLICY_ONLY 仍调用树搜索，只将 value 置零。
本包不以此冒充直接生成，也不提供未经核对的新生成算法。
不包含骨架坐标、rotamer 数据库、训练权重。不要把部署项目整体作为 GitHub 包。
