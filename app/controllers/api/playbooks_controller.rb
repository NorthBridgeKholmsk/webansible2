module Api
  # Список плейбуков с типами ОС из секций (секции загружаются заранее — без N+1).
  class PlaybooksController < BaseController
    def index
      playbooks = Playbook.left_joins(:project_group)
                           .includes(sections: [])
                           .order(Arel.sql("COALESCE(project_groups.name, '')"), :id)

      render json: {
        total: playbooks.count,
        playbooks: playbooks.map do |playbook|
          {
            id: playbook.id,
            name: playbook.name,
            group: playbook.project_group&.name,
            os_types: playbook.sections.map(&:os_type).uniq,
            created_at: playbook.created_at,
            updated_at: playbook.updated_at
          }
        end
      }
    end
  end
end
