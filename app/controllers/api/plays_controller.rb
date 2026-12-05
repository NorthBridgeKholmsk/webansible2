module Api
  # Список плеев (без содержимого), упорядоченный по группам проекта.
  class PlaysController < BaseController
    def index
      plays = Play.left_joins(:project_group)
                   .order(Arel.sql("COALESCE(project_groups.name, '')"), :id)

      render json: {
        total: plays.count,
        plays: plays.map do |play|
          {
            id: play.id,
            name: play.name,
            os_type: play.os_type,
            group: play.project_group&.name,
            created_at: play.created_at,
            updated_at: play.updated_at
          }
        end
      }
    end
  end
end
