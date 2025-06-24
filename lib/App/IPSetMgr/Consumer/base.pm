#!/usr/bin/perl
#################################################################
#################################################################

use strict;

#################################################################
#################################################################
##
## base class for Consumer types

package App::IPSetMgr::Consumer::base;

use App::IPSetMgr::base;
use base qw(App::IPSetMgr::base);

sub
new
{
    my $protoverse = shift;
    my $class      = ref($protoverse) || $protoverse;
    my $self = $class->SUPER::new( shift || {}, @_,
            {

            'name'      => undef,
            'type'      => undef,
            '_bulk'      => undef,

            '_count'    => undef,
            '_count_4'  => undef,
            '_count_6'  => undef,

            }
            );

    return $self;
}

sub
start
{
    my $self = shift;
    print "Set: ", $self->name, " Start\n";
}

sub
apply
{
    my $self = shift;
    foreach (@_)
    {
        print "Set: ", $self->name, " add $_\n";
    }
    return 1;
}

sub
finish
{
    my $self = shift;
    print "Set: ", $self->name, " Finish\n";
}

sub
current_sizes
{
    my $self = shift;
    my $counts = shift;
    $self->_count_4( $counts->{'4'} );
    $self->_count_6( $counts->{'6'} );
    $self->_count( $counts->{'4'} + $counts->{'6'} );
}

sub
prepare_load
{
    my $self = shift;
    my $counts = shift;
    $self->current_sizes( $counts )
        if $counts;
    # perform initialisation actions required prior to loading multiple entries
}

sub
load_entries
{
    my $self = shift;
    my $family = shift;
    my $rows = shift;
    # perform bulk load of rows.
    # family should be '4' or '6'
}

sub
complete_load
{
    my $self = shift;
    # perform post load steps
}

1;


#################################################################
#################################################################

__END__

#################################################################
#################################################################


#################################################################
## vi: sw=4 et
#################################################################
