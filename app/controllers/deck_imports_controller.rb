class DeckImportsController < ApplicationController
  before_action :require_login

  def show
    @deck_import = current_user.deck_imports.find(params[:id])
  end
end
