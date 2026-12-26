library(shiny)

ui <- fluidPage(
  titlePanel("Cars"),
  selectInput("cylinders", "Cylinders", c(4, 6, 8), selectize = FALSE),
  textOutput("count"),
  tableOutput("cars")
)

server <- function(input, output, session) {
  cars <- reactive(mtcars[mtcars$cyl == input$cylinders, c("mpg", "hp", "wt")])
  output$count <- renderText(paste(nrow(cars()), "cars"))
  output$cars <- renderTable(cars())
}

shinyApp(ui, server)
